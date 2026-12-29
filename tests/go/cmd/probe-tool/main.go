package main

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"math"
	"os"
	"os/exec"
	"sort"
	"strconv"
	"strings"
	"time"

	"ruyi.local/host/framing"
)

func main() {
	if len(os.Args) < 2 {
		fmt.Fprintln(os.Stderr, "usage: probe-tool <hostile|bench|framing|summary-hostile|summary-bench> ...")
		os.Exit(2)
	}
	switch os.Args[1] {
	case "hostile":
		os.Exit(runHostile(os.Args[2:]))
	case "bench":
		os.Exit(runBench(os.Args[2:]))
	case "framing":
		os.Exit(runFraming())
	case "summary-hostile":
		os.Exit(summaryHostile(os.Args[2:]))
	case "summary-bench":
		os.Exit(summaryBench(os.Args[2:]))
	default:
		fmt.Fprintf(os.Stderr, "unknown subcommand %q\n", os.Args[1])
		os.Exit(2)
	}
}

type hostileCase struct {
	name  string
	input []byte
}

func hostileCases() []hostileCase {
	return []hostileCase{
		{"deep_array_10k", []byte(strings.Repeat("[", 10000) + strings.Repeat("]", 10000))},
		{"deep_array_open_50k", []byte(strings.Repeat("[", 50000))},
		{"deep_object_20k", []byte(strings.Repeat(`{"a":`, 20000) + "1" + strings.Repeat("}", 20000))},
		{"huge_string_4m", []byte(`{"text":"` + strings.Repeat("y", 4*1024*1024) + `"}`)},
		{"duplicate_keys", []byte(`{"a":1,"a":2}`)},
		{"invalid_utf8", append(append([]byte(`{"a":"`), 0xff, 0xfe), []byte(`"}`)...)},
		{"bad_number", []byte(`{"a":01}`)},
		{"trailing_garbage", []byte(`{"a":1} trailing`)},
		{"embedded_nul", []byte("{\"a\":\"x\x00y\"}")},
	}
}

type hostileResult struct {
	Name      string  `json:"name"`
	OK        bool    `json:"ok"`
	Exit      *int    `json:"exit"`
	Signal    any     `json:"signal"`
	ElapsedMs int64   `json:"elapsedMs"`
	Status    *string `json:"status"`
	Bytes     *int    `json:"bytes"`
	Error     *string `json:"error"`
}

func runHostile(args []string) int {
	if len(args) < 1 {
		fmt.Fprintln(os.Stderr, "usage: probe-tool hostile <binary>")
		return 2
	}
	binary := args[0]
	results := make([]hostileResult, 0, 9)
	graceful := true
	accepted, rejected := 0, 0
	for _, tc := range hostileCases() {
		start := time.Now()
		ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
		cmd := exec.CommandContext(ctx, binary, "hostile")
		cmd.Stdin = bytes.NewReader(tc.input)
		var stdout bytes.Buffer
		cmd.Stdout = &stdout
		err := cmd.Run()
		cancel()
		elapsed := time.Since(start).Milliseconds()
		var exitCode *int
		var errText *string
		if err != nil {
			if exitErr, ok := err.(*exec.ExitError); ok {
				code := exitErr.ExitCode()
				exitCode = &code
			} else {
				msg := err.Error()
				errText = &msg
			}
		} else {
			zero := 0
			exitCode = &zero
		}
		var parsed struct {
			Status *string `json:"status"`
			Bytes  *int    `json:"bytes"`
		}
		_ = json.Unmarshal(bytes.TrimSpace(stdout.Bytes()), &parsed)
		ok := err == nil && exitCode != nil && *exitCode == 0 && parsed.Status != nil
		if parsed.Status != nil {
			if *parsed.Status == "accepted" {
				accepted++
			} else if *parsed.Status == "rejected" {
				rejected++
			}
		}
		if !ok {
			graceful = false
		}
		results = append(results, hostileResult{Name: tc.name, OK: ok, Exit: exitCode, Signal: nil, ElapsedMs: elapsed, Status: parsed.Status, Bytes: parsed.Bytes, Error: errText})
	}
	out := map[string]any{"cases": len(results), "graceful": graceful, "accepted": accepted, "rejected": rejected, "results": results}
	raw, _ := json.MarshalIndent(out, "", "  ")
	fmt.Println(string(raw))
	if graceful {
		return 0
	}
	return 1
}

func summaryHostile(args []string) int {
	if len(args) < 1 {
		return 2
	}
	raw, err := os.ReadFile(args[0])
	if err != nil {
		fmt.Println("unparseable summary")
		return 0
	}
	var summary struct {
		Cases    int  `json:"cases"`
		Graceful bool `json:"graceful"`
		Accepted int  `json:"accepted"`
		Rejected int  `json:"rejected"`
	}
	if json.Unmarshal(raw, &summary) != nil {
		fmt.Println("unparseable summary")
		return 0
	}
	fmt.Printf("cases=%d graceful=%t accepted=%d rejected=%d\n", summary.Cases, summary.Graceful, summary.Accepted, summary.Rejected)
	return 0
}

func runBench(args []string) int {
	if len(args) < 1 {
		fmt.Fprintln(os.Stderr, "usage: probe-tool bench <binary> [roundTrips] [padBytes]")
		return 2
	}
	binary := args[0]
	roundTrips := 2000
	padBytes := 1024
	if len(args) > 1 {
		if v, err := strconv.Atoi(args[1]); err == nil {
			roundTrips = v
		}
	}
	if len(args) > 2 {
		if v, err := strconv.Atoi(args[2]); err == nil {
			padBytes = v
		}
	}
	budgetP95Ms := 2.0
	cmd := exec.Command(binary, "echo")
	stdin, err := cmd.StdinPipe()
	if err != nil {
		fmt.Printf("{\"error\":%q}\n", err.Error())
		return 1
	}
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		fmt.Printf("{\"error\":%q}\n", err.Error())
		return 1
	}
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	if err := cmd.Start(); err != nil {
		fmt.Printf("{\"error\":%q}\n", err.Error())
		return 1
	}
	lines := make(chan string, 8)
	readErr := make(chan error, 1)
	go func() {
		reader := bufio.NewReaderSize(stdout, 1<<20)
		for {
			line, err := reader.ReadString('\n')
			if len(line) > 0 {
				select {
				case lines <- strings.TrimRight(line, "\r\n"):
				default:
					lines <- strings.TrimRight(line, "\r\n")
				}
			}
			if err != nil {
				readErr <- err
				return
			}
		}
	}()
	pad := strings.Repeat("x", padBytes)
	samples := make([]float64, 0, roundTrips)
	badReplies := 0
	fail := func(msg string) int {
		_ = cmd.Process.Kill()
		_ = stdin.Close()
		fmt.Printf("{\"error\":%s,\"stderr\":%s}\n", mustJSON(msg), mustJSON(stderr.String()))
		return 1
	}
	for i := 0; i < roundTrips; i++ {
		request := fmt.Sprintf("{\"jsonrpc\":\"2.0\",\"id\":%d,\"method\":\"ping\",\"params\":{\"pad\":\"%s\"}}\n", i, pad)
		start := time.Now()
		if _, err := io.WriteString(stdin, request); err != nil {
			return fail("write failed: " + err.Error())
		}
		select {
		case line := <-lines:
			elapsed := float64(time.Since(start).Nanoseconds()) / 1e6
			samples = append(samples, elapsed)
			var reply struct {
				JSONRPC string          `json:"jsonrpc"`
				ID      int             `json:"id"`
				Result  json.RawMessage `json:"result"`
			}
			if err := json.Unmarshal([]byte(line), &reply); err != nil || reply.ID != i || reply.JSONRPC != "2.0" || len(reply.Result) == 0 || string(reply.Result) == "null" {
				badReplies++
			}
		case <-time.After(10 * time.Second):
			return fail(fmt.Sprintf("timed out after 10000 ms waiting for echo reply"))
		}
	}
	_ = stdin.Close()
	done := make(chan error, 1)
	go func() { done <- cmd.Wait() }()
	select {
	case err := <-done:
		if err != nil {
			badReplies++
		}
	case <-time.After(5 * time.Second):
		return fail("echo process did not exit")
	}
	sorted := append([]float64{}, samples...)
	sort.Float64s(sorted)
	pick := func(fraction float64) float64 {
		idx := int(math.Ceil(float64(len(sorted))*fraction)) - 1
		if idx < 0 {
			idx = 0
		}
		if idx >= len(sorted) {
			idx = len(sorted) - 1
		}
		return sorted[idx]
	}
	p50 := round4(pick(0.5))
	p95 := round4(pick(0.95))
	sum := 0.0
	for _, v := range samples {
		sum += v
	}
	mean := round4(sum / float64(len(samples)))
	maxMs := round4(sorted[len(sorted)-1])
	pass := badReplies == 0 && p95 <= budgetP95Ms
	out := map[string]any{
		"roundTrips": roundTrips, "padBytes": padBytes, "badReplies": badReplies,
		"p50Ms": p50, "p95Ms": p95, "meanMs": mean, "maxMs": maxMs,
		"budgetP95Ms": budgetP95Ms, "pass": pass,
	}
	raw, _ := json.MarshalIndent(out, "", "  ")
	fmt.Println(string(raw))
	if pass {
		return 0
	}
	return 1
}

func round4(v float64) float64 { return math.Round(v*10000) / 10000 }

func summaryBench(args []string) int {
	if len(args) < 1 {
		return 2
	}
	raw, err := os.ReadFile(args[0])
	if err != nil {
		fmt.Println("unparseable summary")
		return 0
	}
	var summary struct {
		RoundTrips  int      `json:"roundTrips"`
		PadBytes    int      `json:"padBytes"`
		P50Ms       *float64 `json:"p50Ms"`
		P95Ms       *float64 `json:"p95Ms"`
		MaxMs       *float64 `json:"maxMs"`
		BudgetP95Ms *float64 `json:"budgetP95Ms"`
		Pass        bool     `json:"pass"`
		Error       string   `json:"error"`
	}
	if json.Unmarshal(raw, &summary) != nil {
		fmt.Println("unparseable summary")
		return 0
	}
	if summary.Error != "" {
		fmt.Println("error=" + summary.Error)
		return 0
	}
	fmt.Printf("roundTrips=%d padBytes=%d p50=%vms p95=%vms max=%vms budgetP95=%vms pass=%t\n",
		summary.RoundTrips, summary.PadBytes, deref(summary.P50Ms), deref(summary.P95Ms), deref(summary.MaxMs), deref(summary.BudgetP95Ms), summary.Pass)
	return 0
}

func deref(v *float64) float64 {
	if v == nil {
		return 0
	}
	return *v
}

func mustJSON(v string) string {
	b, _ := json.Marshal(v)
	return string(b)
}

func runFraming() int {
	const maxFrame = 16 * 1024 * 1024
	samples := []map[string]any{
		{"jsonrpc": "2.0", "id": 1, "method": "ping", "params": map[string]any{"ok": true}},
		{"jsonrpc": "2.0", "id": 2, "result": map[string]any{"text": "你好世界 🚀\nline2"}},
	}
	var joined []byte
	for _, sample := range samples {
		frame, err := framing.EncodeFrame(sample, maxFrame)
		if err != nil {
			fmt.Printf("{\"ok\":false,\"error\":%q}\n", err.Error())
			return 1
		}
		joined = append(joined, frame...)
	}
	dec := framing.NewNdjsonDecoder(maxFrame)
	var out []json.RawMessage
	for i := 0; i < len(joined); i += 3 {
		end := i + 3
		if end > len(joined) {
			end = len(joined)
		}
		msgs, err := dec.Push(joined[i:end])
		if err != nil {
			fmt.Printf("{\"ok\":false,\"error\":%q}\n", err.Error())
			return 1
		}
		out = append(out, msgs...)
	}
	if err := dec.Finish(); err != nil {
		fmt.Printf("{\"ok\":false,\"error\":%q}\n", err.Error())
		return 1
	}
	rejectedInvalid := false
	if _, err := framing.NewNdjsonDecoder(maxFrame).Push([]byte("{bad}\n")); err != nil {
		rejectedInvalid = true
	}
	rejectedTrailing := false
	trailDec := framing.NewNdjsonDecoder(maxFrame)
	if _, err := trailDec.Push([]byte(`{"a":1}`)); err == nil && trailDec.Finish() != nil {
		rejectedTrailing = true
	}
	overhead := len(`{"pad":""}`)
	padLen := maxFrame - overhead
	exactFrame, err := framing.EncodeFrame(map[string]any{"pad": strings.Repeat("x", padLen)}, maxFrame)
	exact16MiB := false
	if err == nil && len(exactFrame) == maxFrame+1 {
		decExact := framing.NewNdjsonDecoder(maxFrame)
		msgs, err := decExact.Push(exactFrame)
		exact16MiB = err == nil && len(msgs) == 1 && decExact.Finish() == nil
	}
	_, err = framing.EncodeFrame(map[string]any{"pad": strings.Repeat("x", padLen+1)}, maxFrame)
	oversizeRejected := err == framing.ErrFrameTooLarge
	ok := len(out) == 2 && exact16MiB && oversizeRejected && rejectedInvalid && rejectedTrailing
	if len(out) == 2 {
		var second struct {
			Result map[string]string `json:"result"`
		}
		_ = json.Unmarshal(out[1], &second)
		if second.Result["text"] != "你好世界 🚀\nline2" {
			ok = false
		}
	}
	result := map[string]any{"ok": ok, "frames": len(out), "exact16MiB": exact16MiB, "oversizeRejected": oversizeRejected, "rejectedInvalid": rejectedInvalid, "rejectedTrailing": rejectedTrailing}
	raw, _ := json.MarshalIndent(result, "", "  ")
	fmt.Println(string(raw))
	if ok {
		return 0
	}
	return 1
}
