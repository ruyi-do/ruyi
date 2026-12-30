package main

import (
	"fmt"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"testing"
	"time"
)

// fakeKernelScript is a minimal NDJSON ehabi peer that performs one lsp.query
// so the host spawns and warms its configured LSP server, then idles until
// stdin closes.
const fakeKernelScript = `#!/usr/bin/env python3
import json, os, sys, time

def send(obj):
    sys.stdout.write(json.dumps(obj) + "\n")
    sys.stdout.flush()

def read_msg():
    line = sys.stdin.readline()
    if not line:
        return None
    try:
        return json.loads(line)
    except Exception:
        return None

send({"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_lspclose"}})
init = read_msg()
if not init:
    sys.exit(0)
try:
    digest = init["result"]["policyDigest"]
except Exception:
    sys.exit(0)
ws = os.environ["RUYI_TEST_WS"]
now = int(time.time() * 1000)
tok = {
    "capId": "cap_lsp1", "sessionId": "ses_lspclose", "turn": 1, "step": 1,
    "effectKind": "LspQuery", "ops": ["query"], "resources": [ws + "/doc.txt"],
    "write": False, "preset": "build", "policyDigest": digest,
    "issuedAt": now, "expiresAt": now + 60000,
}
send({"jsonrpc":"2.0","id":2,"method":"lsp.query","params":{"op":"documentSymbol","path": ws + "/doc.txt","token":tok}})
while True:
    m = read_msg()
    if m is None:
        break
`

// fakeLspScript writes its pid to $RUYI_TEST_LSP_PID and then serves a small
// LSP stdio handshake, staying alive until told to exit.
const fakeLspScript = `#!/usr/bin/env python3
import json, os, sys
with open(os.environ["RUYI_TEST_LSP_PID"], "w") as f:
    f.write(str(os.getpid()))
def read_msg():
    headers = {}
    while True:
        line = sys.stdin.buffer.readline()
        if not line:
            return None
        s = line.decode().strip()
        if not s:
            break
        k, v = s.split(":", 1)
        headers[k.lower()] = v.strip()
    n = int(headers["content-length"])
    return json.loads(sys.stdin.buffer.read(n).decode())
def send(obj):
    b = json.dumps(obj).encode()
    sys.stdout.buffer.write(f"Content-Length: {len(b)}\r\n\r\n".encode() + b)
    sys.stdout.buffer.flush()
while True:
    m = read_msg()
    if m is None:
        break
    mid = m.get("id")
    meth = m.get("method")
    if meth == "initialize":
        send({"jsonrpc":"2.0","id":mid,"result":{"capabilities":{"documentSymbolProvider":True}}})
    elif meth == "textDocument/documentSymbol":
        send({"jsonrpc":"2.0","id":mid,"result":[{"name":"FakeSym","kind":12}]})
    elif meth == "shutdown":
        with open(os.environ["RUYI_TEST_LSP_SHUTDOWN"], "w") as f:
            f.write("shutdown")
        send({"jsonrpc":"2.0","id":mid,"result":None})
    elif meth == "exit":
        break
`

// TestRuyiHostSIGTERMClearsWarmLSP asserts GAP-05: on SIGTERM the host calls
// lspMgr.Close() and reaps the LSP child it had warmed up.
func TestRuyiHostSIGTERMClearsWarmLSP(t *testing.T) {
	if _, err := exec.LookPath("python3"); err != nil {
		t.Skip("python3 not available")
	}
	dir := t.TempDir()
	bin := filepath.Join(dir, "ruyi-host")
	build := exec.Command("go", "build", "-o", bin, ".")
	if out, err := build.CombinedOutput(); err != nil {
		t.Fatalf("build ruyi-host failed: %v\n%s", err, string(out))
	}

	ws := filepath.Join(dir, "ws")
	if err := os.MkdirAll(ws, 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(ws, "doc.txt"), []byte("alpha\nbeta\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	realWS, err := filepath.EvalSymlinks(ws)
	if err != nil {
		t.Fatal(err)
	}

	fakeLsp := filepath.Join(dir, "fake-lsp.py")
	if err := os.WriteFile(fakeLsp, []byte(fakeLspScript), 0o755); err != nil {
		t.Fatal(err)
	}
	fakeKernel := filepath.Join(dir, "fake-kernel.py")
	if err := os.WriteFile(fakeKernel, []byte(fakeKernelScript), 0o755); err != nil {
		t.Fatal(err)
	}

	pidFile := filepath.Join(dir, "lsp.pid")
	ruyiHome := filepath.Join(dir, "ruyi-home")
	if err := os.MkdirAll(ruyiHome, 0o700); err != nil {
		t.Fatal(err)
	}
	cfg := fmt.Sprintf(`{"lsp": [{"command": ["python3", %q], "extensions": [".txt"]}]}`, fakeLsp)
	if err := os.WriteFile(filepath.Join(ruyiHome, "ruyi.json"), []byte(cfg), 0o600); err != nil {
		t.Fatal(err)
	}

	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	port := ln.Addr().(*net.TCPAddr).Port
	_ = ln.Close()
	baseURL := fmt.Sprintf("http://127.0.0.1:%d", port)

	cmd := exec.Command(bin,
		"-host", "127.0.0.1",
		"-port", fmt.Sprintf("%d", port),
		"-db", ":memory:",
		"-blobs", filepath.Join(dir, "blobs"),
		"-snapshots", filepath.Join(dir, "snaps"),
		"-workspace", realWS,
		"-kernel", fakeKernel,
	)
	shutdownFile := filepath.Join(dir, "lsp.shutdown")
	cmd.Env = append(os.Environ(), "RUYI_HOME="+ruyiHome, "RUYI_TEST_WS="+realWS, "RUYI_TEST_LSP_PID="+pidFile, "RUYI_TEST_LSP_SHUTDOWN="+shutdownFile)
	if err := cmd.Start(); err != nil {
		t.Fatalf("start ruyi-host: %v", err)
	}
	defer func() {
		if cmd.ProcessState == nil {
			_ = cmd.Process.Kill()
			_, _ = cmd.Process.Wait()
		}
	}()

	deadline := time.Now().Add(10 * time.Second)
	for {
		resp, err := http.Get(baseURL + "/health")
		if err == nil && resp.StatusCode == http.StatusOK {
			_ = resp.Body.Close()
			break
		}
		if time.Now().After(deadline) {
			t.Fatalf("host never became ready: %v", err)
		}
		time.Sleep(30 * time.Millisecond)
	}

	cr, err := http.Post(baseURL+"/sessions", "application/json", strings.NewReader(`{"sessionId":"ses_lspclose"}`))
	if err != nil {
		t.Fatalf("create session: %v", err)
	}
	_ = cr.Body.Close()
	if cr.StatusCode >= 300 {
		t.Fatalf("create session status=%d", cr.StatusCode)
	}

	var lspPid int
	for {
		raw, err := os.ReadFile(pidFile)
		if err == nil && len(raw) > 0 {
			if _, scanErr := fmt.Sscanf(string(raw), "%d", &lspPid); scanErr == nil && lspPid > 0 {
				break
			}
		}
		if time.Now().After(deadline) {
			t.Fatal("LSP child never started (pid file never appeared)")
		}
		time.Sleep(30 * time.Millisecond)
	}

	if err := syscall.Kill(lspPid, 0); err != nil {
		t.Fatalf("LSP child (pid %d) not alive before SIGTERM: %v", lspPid, err)
	}

	if err := cmd.Process.Signal(syscall.SIGTERM); err != nil {
		t.Fatalf("send SIGTERM: %v", err)
	}
	if err := cmd.Wait(); err != nil {
		t.Fatalf("expected clean exit on SIGTERM, got: %v", err)
	}

	// A graceful close must send the LSP shutdown handshake; without lspMgr.Close
	// the child would only see EOF when the host process exits.
	sawGraceful := false
	for i := 0; i < 100; i++ {
		if b, err := os.ReadFile(shutdownFile); err == nil && strings.Contains(string(b), "shutdown") {
			sawGraceful = true
			break
		}
		time.Sleep(20 * time.Millisecond)
	}
	if !sawGraceful {
		t.Fatal("LSP child did not receive a shutdown handshake after host SIGTERM")
	}

	gone := false
	for i := 0; i < 100; i++ {
		if err := syscall.Kill(lspPid, 0); err != nil {
			gone = true
			break
		}
		time.Sleep(20 * time.Millisecond)
	}
	if !gone {
		t.Fatalf("LSP child pid %d still alive after host SIGTERM", lspPid)
	}
}
