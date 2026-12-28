package ehabi

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"os/exec"
	"sync"

	"ruyi.local/host/framing"
)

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
	var stderrBuf bytes.Buffer
	cmd.Stderr = &stderrBuf

	if err := cmd.Start(); err != nil {
		return KernelRunResult{}, err
	}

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
	isBlockingMethod := func(raw []byte) bool {
		var m struct {
			Method string `json:"method"`
		}
		if json.Unmarshal(raw, &m) != nil {
			return false
		}
		switch m.Method {
		case "permission.ask", "question.ask", "llm.call", "inbox.claim", "shell.exec":
			return true
		default:
			return false
		}
	}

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
				if isBlockingMethod(raw) {
					msg := append([]byte(nil), raw...)
					wg.Add(1)
					go func() {
						defer wg.Done()
						if resp := srv.Handle(runCtx, msg); resp != nil {
							if wErr := writeFrame(resp); wErr != nil {
								cancelRun()
							}
						}
					}()
					continue
				}
				if resp := srv.Handle(runCtx, raw); resp != nil {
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
