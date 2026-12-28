package main

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"time"
)

const ruyiPackageName = "@ruyido/ruyi"

type parsedSemver struct {
	major, minor, patch int
	pre                 []string
}

func parseSemverString(raw string) (parsedSemver, bool) {
	s := strings.TrimPrefix(strings.TrimSpace(raw), "v")
	if idx := strings.IndexByte(s, '+'); idx >= 0 {
		s = s[:idx]
	}
	var pre []string
	if idx := strings.IndexByte(s, '-'); idx >= 0 {
		pre = strings.Split(s[idx+1:], ".")
		s = s[:idx]
	}
	parts := strings.Split(s, ".")
	if len(parts) != 3 {
		return parsedSemver{}, false
	}
	maj, e1 := strconv.Atoi(parts[0])
	min, e2 := strconv.Atoi(parts[1])
	pat, e3 := strconv.Atoi(parts[2])
	if e1 != nil || e2 != nil || e3 != nil || maj < 0 || min < 0 || pat < 0 {
		return parsedSemver{}, false
	}
	return parsedSemver{major: maj, minor: min, patch: pat, pre: pre}, true
}

func compareSemver(a, b string) int {
	pa, okA := parseSemverString(a)
	pb, okB := parseSemverString(b)
	if !okA || !okB {
		if a == b {
			return 0
		}
		return -1
	}
	if pa.major != pb.major {
		if pa.major < pb.major {
			return -1
		}
		return 1
	}
	if pa.minor != pb.minor {
		if pa.minor < pb.minor {
			return -1
		}
		return 1
	}
	if pa.patch != pb.patch {
		if pa.patch < pb.patch {
			return -1
		}
		return 1
	}
	if len(pa.pre) == 0 && len(pb.pre) == 0 {
		return 0
	}
	if len(pa.pre) == 0 {
		return 1
	}
	if len(pb.pre) == 0 {
		return -1
	}
	maxLen := len(pa.pre)
	if len(pb.pre) > maxLen {
		maxLen = len(pb.pre)
	}
	for i := 0; i < maxLen; i++ {
		if i >= len(pa.pre) {
			return -1
		}
		if i >= len(pb.pre) {
			return 1
		}
		if pa.pre[i] == pb.pre[i] {
			continue
		}
		na, ea := strconv.Atoi(pa.pre[i])
		nb, eb := strconv.Atoi(pb.pre[i])
		if ea == nil && eb == nil {
			if na < nb {
				return -1
			}
			return 1
		}
		if ea == nil {
			return -1
		}
		if eb == nil {
			return 1
		}
		if pa.pre[i] < pb.pre[i] {
			return -1
		}
		return 1
	}
	return 0
}

type updateOptions struct {
	Tag         string
	CheckOnly   bool
	AsJSON      bool
	RegistryURL string
	CurrentVer  string
	RunInstall  func(cmd string, args []string) error
}

func runUpdateCLI(opts updateOptions, stdout, stderr io.Writer) int {
	if opts.Tag == "" {
		opts.Tag = "latest"
	}
	if opts.CurrentVer == "" {
		opts.CurrentVer = ruyiVersion
	}
	if opts.RegistryURL == "" {
		opts.RegistryURL = "https://registry.npmjs.org"
	}
	endpoint := strings.TrimRight(opts.RegistryURL, "/") + "/" + url.PathEscape(ruyiPackageName) + "/" + url.PathEscape(opts.Tag)
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		fmt.Fprintf(stderr, "[ruyi] invalid registry URL: %v\n", err)
		return 1
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		fmt.Fprintf(stderr, "[ruyi] failed to query npm registry: %v\n", err)
		return 1
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		fmt.Fprintf(stderr, "[ruyi] failed to query npm registry (HTTP %d) for %s@%s\n", resp.StatusCode, ruyiPackageName, opts.Tag)
		return 1
	}
	var meta struct {
		Version string `json:"version"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&meta); err != nil || meta.Version == "" {
		fmt.Fprintf(stderr, "[ruyi] npm registry returned no version for %s@%s\n", ruyiPackageName, opts.Tag)
		return 1
	}
	cmp := compareSemver(opts.CurrentVer, meta.Version)
	updateAvail := cmp != 0
	if opts.Tag == "latest" {
		updateAvail = cmp < 0
	}
	installCmd := "npm"
	installArgs := []string{"install", "-g", ruyiPackageName + "@" + meta.Version}
	cmdHint := installCmd + " " + strings.Join(installArgs, " ")

	emit := func(payload map[string]any, text string) {
		if opts.AsJSON {
			b, _ := json.MarshalIndent(payload, "", "  ")
			fmt.Fprintln(stdout, string(b))
		} else {
			fmt.Fprintln(stdout, text)
		}
	}

	if !updateAvail {
		emit(map[string]any{
			"packageName":     ruyiPackageName,
			"currentVersion":  opts.CurrentVer,
			"targetVersion":   meta.Version,
			"updateAvailable": false,
			"updated":         false,
		}, fmt.Sprintf("[ruyi] %s is already up to date (%s).", ruyiPackageName, opts.CurrentVer))
		return 0
	}

	if opts.CheckOnly {
		emit(map[string]any{
			"packageName":     ruyiPackageName,
			"currentVersion":  opts.CurrentVer,
			"targetVersion":   meta.Version,
			"updateAvailable": true,
			"command":         cmdHint,
			"updated":         false,
		}, fmt.Sprintf("[ruyi] update available: %s -> %s\nRun: %s", opts.CurrentVer, meta.Version, cmdHint))
		return 0
	}

	run := opts.RunInstall
	if run == nil {
		run = func(cmd string, args []string) error {
			c := exec.Command(cmd, args...)
			c.Stdout = os.Stdout
			c.Stderr = os.Stderr
			c.Stdin = os.Stdin
			return c.Run()
		}
	}
	if !opts.AsJSON {
		fmt.Fprintf(stdout, "[ruyi] updating %s: %s -> %s (%s)\n", ruyiPackageName, opts.CurrentVer, meta.Version, cmdHint)
	}
	if err := run(installCmd, installArgs); err != nil {
		fmt.Fprintf(stderr, "[ruyi] update failed: %v\n", err)
		return 1
	}
	emit(map[string]any{
		"packageName":     ruyiPackageName,
		"currentVersion":  opts.CurrentVer,
		"targetVersion":   meta.Version,
		"updateAvailable": true,
		"command":         cmdHint,
		"updated":         true,
	}, fmt.Sprintf("[ruyi] updated %s to %s.", ruyiPackageName, meta.Version))
	return 0
}
