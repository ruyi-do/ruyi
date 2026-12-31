package ehabi

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"os/exec"
	"sync"

	"ruyi.local/host/framing"
)

const maxKernelStderrBytes = 64 * 1024

// cappedBuffer retains at most the trailing limit bytes written to it.
type cappedBuffer struct {
	mu        sync.Mutex
	buf       []byte
	limit     int
	truncated bool
}

func (b *cappedBuffer) Write(p []byte) (int, error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	if b.limit <= 0 {
		return len(p), nil
	}
	if len(p) >= b.limit {
		b.buf = append(b.buf[:0], p[len(p)-b.limit:]...)
		b.truncated = true
		return len(p), nil
	}
	b.buf = append(b.buf, p...)
	if len(b.buf) > b.limit {
		drop := len(b.buf) - b.limit
		copy(b.buf, b.buf[drop:])
		b.buf = b.buf[:b.limit]
		b.truncated = true
	}
	return len(p), nil
}

func (b *cappedBuffer) String() string {
	b.mu.Lock()
	defer b.mu.Unlock()
	if b.truncated {
		return "[stderr truncated to last 64 KiB]\n" + string(b.buf)
	}
	return string(b.buf)
}

// KernelRunResult captures the exit outcome and stderr diagnostics of a Blood kernel process.
type KernelRunResult struct {
	ExitCode int
	Stderr   string
}

// RunKernel spawns kernelBinary with args, connects stdio NDJSON to srv, and blocks until exit.
func RunKernel(ctx context.Context, kernelBinary string, args []string, srv *Server) (KernelRunResult, error) {
	cmd := exec.CommandContext(ctx, kernelBinary, args...)
	stdin, err := cmd.StdinPipe()
	if err != nil {
		return KernelRunResult{}, err
	}
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		return KernelRunResult{}, err
	}
	stderrBuf := &cappedBuffer{limit: maxKernelStderrBytes}
	cmd.Stderr = stderrBuf

	if err := cmd.Start(); err != nil {
		return KernelRunResult{}, err
	}
	srv.setKernelPID(cmd.Process.Pid)
	defer srv.setKernelPID(0)

	var writeMu sync.Mutex
	writeFrame := func(payload any) error {
		frame, err := framing.EncodeFrame(payload, framing.DefaultMaxFrameBytes)
		if err != nil {
			return err
		}
		writeMu.Lock()
		defer writeMu.Unlock()
		_, err = stdin.Write(frame)
		return err
	}

	srv.SetNotify(func(method string, params any) {
		_ = writeFrame(map[string]any{
			"jsonrpc": "2.0",
			"method":  method,
			"params":  params,
		})
	})

	runCtx, cancelRun := context.WithCancel(ctx)
	var wg sync.WaitGroup

	dec := framing.NewNdjsonDecoder(framing.DefaultMaxFrameBytes)
	buf := make([]byte, 32*1024)
	writeFailed := false
readLoop:
	for {
		n, rErr := stdout.Read(buf)
		if n > 0 {
			msgs, dErr := dec.Push(buf[:n])
			if dErr != nil {
				cancelRun()
				wg.Wait()
				_ = stdin.Close()
				_ = cmd.Wait()
				return KernelRunResult{ExitCode: -1, Stderr: stderrBuf.String()}, fmt.Errorf("frame decode error: %w", dErr)
			}
			for _, raw := range msgs {
				if isBlockingEhabiMethod(raw) {
					msg := append([]byte(nil), raw...)
					wg.Add(1)
					go func() {
						defer wg.Done()
						if resp := handleEhabiSafely(runCtx, srv, msg); resp != nil {
							if wErr := writeFrame(resp); wErr != nil {
								cancelRun()
							}
						}
					}()
					continue
				}
				if resp := handleEhabiSafely(runCtx, srv, raw); resp != nil {
					if wErr := writeFrame(resp); wErr != nil {
						writeFailed = true
						cancelRun()
						break readLoop
					}
				}
			}
		}
		if rErr != nil {
			if rErr != io.EOF {
				break
			}
			break
		}
		if writeFailed || runCtx.Err() != nil {
			break
		}
	}
	cancelRun()
	wg.Wait()
	_ = stdin.Close()
	waitErr := cmd.Wait()
	code := 0
	if waitErr != nil {
		if ee, ok := waitErr.(*exec.ExitError); ok {
			code = ee.ExitCode()
		} else {
			code = -1
		}
	}
	return KernelRunResult{ExitCode: code, Stderr: stderrBuf.String()}, nil
}

// isBlockingEhabiMethod lists effect/streaming methods that must run concurrently so a
// slow effect never stalls log.append or other kernel requests.
func isBlockingEhabiMethod(raw []byte) bool {
	var m struct {
		Method string `json:"method"`
	}
	if json.Unmarshal(raw, &m) != nil {
		return false
	}
	switch m.Method {
	case "permission.ask", "question.ask", "llm.call", "compact.summarize", "inbox.claim",
		"shell.exec", "fs.read", "fs.write", "fs.edit", "fs.patch",
		"lsp.query", "mcp.call", "snapshot.create", "snapshot.restore":
		return true
	default:
		return false
	}
}

// handleEhabiSafely isolates handler panics into JSON-RPC errors so one bad request cannot crash the host.
func handleEhabiSafely(ctx context.Context, srv *Server, raw []byte) (resp *rpcResponse) {
	defer func() {
		if recover() == nil {
			return
		}
		var env struct {
			ID json.RawMessage `json:"id"`
		}
		_ = json.Unmarshal(raw, &env)
		if len(env.ID) == 0 {
			resp = nil
			return
		}
		resp = errResp(env.ID, -32603, "internal server error", map[string]string{"code": "INTERNAL_ERROR"})
	}()
	return srv.Handle(ctx, raw)
}
