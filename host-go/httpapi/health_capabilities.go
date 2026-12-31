package httpapi

import (
	"os"
	"runtime"
)

const (
	sandboxExecPath = "/usr/bin/sandbox-exec"
	bwrapPath       = "/usr/bin/bwrap"
)

type capabilityStatus struct {
	Available bool   `json:"available"`
	Backend   string `json:"backend,omitempty"`
	Reason    string `json:"reason,omitempty"`
}

// healthCapabilities is the platform capability matrix surfaced by /health.
// `available` only reports capabilities that are actually wired on this
// platform; planned or unimplemented paths stay false with a reason.
type healthCapabilities struct {
	Platform    string           `json:"platform"`
	Sandbox     capabilityStatus `json:"sandbox"`
	PTY         capabilityStatus `json:"pty"`
	Browser     capabilityStatus `json:"browser"`
	Credentials capabilityStatus `json:"credentials"`
	ComputerUse capabilityStatus `json:"computerUse"`
	Updater     capabilityStatus `json:"updater"`
}

func pathExists(path string) bool {
	_, err := os.Stat(path)
	return err == nil
}

func executableFileAvailable(path string) bool {
	info, err := os.Stat(path)
	if err != nil {
		return false
	}
	return !info.IsDir() && info.Mode()&0o111 != 0
}

func detectSandboxCapability(goos string, executableExists func(string) bool) capabilityStatus {
	switch goos {
	case "darwin":
		if executableExists(sandboxExecPath) {
			return capabilityStatus{Available: true, Backend: "seatbelt"}
		}
		return capabilityStatus{Reason: "sandbox-exec missing"}
	case "linux":
		if executableExists(bwrapPath) {
			return capabilityStatus{Available: true, Backend: "bwrap"}
		}
		return capabilityStatus{Reason: "bubblewrap (bwrap) missing"}
	default:
		return capabilityStatus{Reason: "sandbox is not implemented on " + goos}
	}
}

func detectPTYCapability(goos string, exists func(string) bool) capabilityStatus {
	if goos != "darwin" {
		return capabilityStatus{Reason: "interactive PTY terminal is currently supported on macOS only"}
	}
	if !exists("/dev/ptmx") {
		return capabilityStatus{Reason: "/dev/ptmx missing"}
	}
	return capabilityStatus{Available: true, Backend: "posix-pty"}
}

func detectCredentialsCapability() capabilityStatus {
	return capabilityStatus{Available: true, Backend: "auth.json"}
}

func detectComputerUseCapability() capabilityStatus {
	return capabilityStatus{Reason: "computer use automation is not implemented"}
}

func detectUpdaterCapability(goos string) capabilityStatus {
	if goos == "darwin" {
		return capabilityStatus{Available: true, Backend: "macos-dmg"}
	}
	return capabilityStatus{Reason: "automatic updates are currently macOS-only"}
}

func (s *Server) detectBrowserCapability() capabilityStatus {
	if s.browser == nil || !s.browser.HasBackend() {
		return capabilityStatus{Reason: "no headless browser backend attached"}
	}
	return capabilityStatus{Available: true, Backend: s.browser.BackendName()}
}

func (s *Server) healthCapabilities() healthCapabilities {
	platform := runtime.GOOS
	return healthCapabilities{
		Platform:    platform,
		Sandbox:     detectSandboxCapability(platform, executableFileAvailable),
		PTY:         detectPTYCapability(platform, pathExists),
		Browser:     s.detectBrowserCapability(),
		Credentials: detectCredentialsCapability(),
		ComputerUse: detectComputerUseCapability(),
		Updater:     detectUpdaterCapability(platform),
	}
}
