package main

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/url"
	"os"
	"strconv"
	"strings"
	"time"
)

const ruyiVersion = "0.3.0"

type cliOptions struct {
	Command        string
	Subcommand     string
	Task           string
	URL            string
	Token          string
	SessionID      string
	JobID          string
	ApprovalID     string
	QuestionID     string
	Decision       string
	Answer         string
	SnapshotID     string
	TargetSeq      int
	SaveRule       bool
	Data           string
	HasData        bool
	Offset         int
	Limit          int
	JSON           bool
	Help           bool
	Version        bool
	Check          bool
	Tag            string
	Provider       string
	APIKey         string
	PermissionMode string
	ApprovalPolicy string
	Delivery       string
	Format         string
	TimeoutMs      int
}

func formatHelp(topic string) string {
	switch topic {
	case "run":
		topic = "headless"
	case "status":
		topic = "health"
	case "upgrade":
		topic = "update"
	}
	switch topic {
	case "auth":
		return strings.Join([]string{
			"ruyi auth - Manage provider API keys in ~/.local/share/ruyi/auth.json (0600)",
			"",
			"Usage:",
			"  ruyi auth list [--json]",
			"  ruyi auth login <provider> [--key KEY] [--json]",
			"  ruyi auth logout <provider> [--json]",
			"",
		}, "\n")
	case "update":
		return strings.Join([]string{
			"ruyi update (alias: upgrade) - Check for and install CLI updates",
			"",
			"Usage:",
			"  ruyi update [--check] [--tag TAG|VERSION] [--json]",
			"",
		}, "\n")
	case "tui":
		return strings.Join([]string{
			"ruyi tui - Launch the interactive terminal UI",
			"",
			"Usage:",
			"  ruyi tui [--url URL] [--token TOKEN] [--session-id ID] [--mode build|plan]",
			"",
			"Interactive commands:",
			"  /help  /mode build|plan  /models  /model <id>  /sessions  /switch <id>",
			"  /fork  /compact  /interrupt  /jobs  /output <id>  /input <id> <text>",
			"  /kill <id>  /rules  /unrule <id>  /answer <text>  /undo  /redo  /quit",
			"",
		}, "\n")
	case "headless":
		return strings.Join([]string{
			"ruyi run (alias: headless) - Run a task non-interactively over HTTP + SSE",
			"",
			"Usage:",
			"  ruyi run \"task\" [--url URL] [--token TOKEN] [--session-id ID] [--json]",
			"                  [--permission-mode build|plan] [--approval-policy ask|never]",
			"                  [--delivery steer|queue] [--timeout-ms N]",
			"",
		}, "\n")
	default:
		return strings.Join([]string{
			fmt.Sprintf("ruyi %s - Unified Go CLI + TUI client for Ruyi", ruyiVersion),
			"",
			"Usage:",
			"  ruyi                      Launch interactive TUI",
			"  ruyi <command> [options]",
			"",
			"Commands:",
			"  tui                       Launch the interactive terminal UI",
			"  run, headless \"task\"      Run a task non-interactively over HTTP + SSE",
			"  auth [list|login|logout]  Manage provider API keys (0600 auth.json)",
			"  providers                 List configured model providers and auth status",
			"  models                    List available provider/model entries (--provider ID)",
			"  sessions                  List sessions on the host",
			"  health, status            Check host connectivity and health",
			"  metrics                   Fetch session metrics (json | jsonl | otel)",
			"  export                    Export session metrics/traces (default: jsonl)",
			"  jobs                      List background shell/PTY jobs for a session",
			"  job-output                Read live or persisted output bytes from a job",
			"  job-input                 Send stdin text to an interactive PTY job",
			"  job-kill                  Terminate a running background job",
			"  approvals                 List pending approvals for a session",
			"  approve                   Respond to an approval (--decision allow|deny|cancel, --save-rule)",
			"  questions                 List pending questions for a session",
			"  answer                    Answer a pending question (--answer TEXT)",
			"  snapshots, reverts        List session snapshots or revert records",
			"  revert-stage/commit/cancel  Stage, commit, or cancel a snapshot revert",
			"  update, upgrade           Check for and install updates from npm",
			"  help [command]            Show help for a command",
			"  version                   Print version",
			"",
			"Global options:",
			"  --url URL                 Host HTTP URL (env: RUYI_HOST_URL, default: http://127.0.0.1:8787)",
			"  --token TOKEN             Bearer client token (env: RUYI_CLIENT_TOKEN)",
			"  -h, --help                Show help message",
			"  -v, --version             Print version",
			"",
		}, "\n")
	}
}

func splitFlag(raw string) (string, string, bool) {
	if strings.HasPrefix(raw, "--") {
		if eq := strings.IndexByte(raw, '='); eq > 2 {
			return raw[:eq], raw[eq+1:], true
		}
	}
	return raw, "", false
}

func parseCLIArgs(argv []string) (cliOptions, error) {
	defaultURL := os.Getenv("RUYI_HOST_URL")
	if defaultURL == "" {
		defaultURL = "http://127.0.0.1:8787"
	}
	opts := cliOptions{
		Command:   "tui",
		URL:       defaultURL,
		Token:     os.Getenv("RUYI_CLIENT_TOKEN"),
		Delivery:  "steer",
		Format:    "json",
		Limit:     65536,
		TimeoutMs: 120000,
		Tag:       "latest",
		TargetSeq: -1,
	}
	if len(argv) == 0 {
		return opts, nil
	}
	first := argv[0]
	start := 1
	switch first {
	case "-h", "--help":
		opts.Command = "help"
		opts.Help = true
		return opts, nil
	case "help":
		opts.Command = "help"
		opts.Help = true
		if len(argv) > 1 {
			opts.Subcommand = argv[1]
		}
		return opts, nil
	case "-v", "--version", "version":
		opts.Command = "version"
		opts.Version = true
		return opts, nil
	default:
		if strings.HasPrefix(first, "-") {
			// Legacy ruyi-tui flag invocation: e.g. `ruyi-tui -url ... -session ...`
			opts.Command = "tui"
			start = 0
		} else {
			opts.Command = first
		}
	}
	if opts.Command == "export" {
		opts.Format = "jsonl"
	}

	var positional []string
	for i := start; i < len(argv); i++ {
		raw := argv[i]
		flagName, inlineVal, hasInline := splitFlag(raw)
		take := func() (string, error) {
			if hasInline {
				return inlineVal, nil
			}
			if i+1 >= len(argv) {
				return "", fmt.Errorf("%s requires a value", flagName)
			}
			i++
			return argv[i], nil
		}
		switch flagName {
		case "-h", "--help":
			opts.Help = true
		case "-v", "--version":
			opts.Version = true
		case "--json":
			opts.JSON = true
		case "--check":
			opts.Check = true
		case "-url", "--url":
			v, err := take()
			if err != nil {
				return opts, err
			}
			opts.URL = v
		case "-token", "--token":
			v, err := take()
			if err != nil {
				return opts, err
			}
			opts.Token = v
		case "-session", "--session", "--session-id":
			v, err := take()
			if err != nil {
				return opts, err
			}
			opts.SessionID = v
		case "--job-id":
			v, err := take()
			if err != nil {
				return opts, err
			}
			opts.JobID = v
		case "--approval-id":
			v, err := take()
			if err != nil {
				return opts, err
			}
			opts.ApprovalID = v
		case "--question-id":
			v, err := take()
			if err != nil {
				return opts, err
			}
			opts.QuestionID = v
		case "--decision":
			v, err := take()
			if err != nil {
				return opts, err
			}
			if v != "allow" && v != "deny" && v != "cancel" {
				return opts, fmt.Errorf("invalid --decision: %s", v)
			}
			opts.Decision = v
		case "--answer":
			v, err := take()
			if err != nil {
				return opts, err
			}
			opts.Answer = v
		case "--snapshot-id":
			v, err := take()
			if err != nil {
				return opts, err
			}
			opts.SnapshotID = v
		case "--target-seq":
			v, err := take()
			if err != nil {
				return opts, err
			}
			n, err := strconv.Atoi(v)
			if err != nil || n < 0 {
				return opts, fmt.Errorf("invalid --target-seq: %s", v)
			}
			opts.TargetSeq = n
		case "--save-rule":
			opts.SaveRule = true
		case "--data":
			v, err := take()
			if err != nil {
				return opts, err
			}
			opts.Data = v
			opts.HasData = true
		case "--key":
			v, err := take()
			if err != nil {
				return opts, err
			}
			opts.APIKey = v
		case "--tag":
			v, err := take()
			if err != nil {
				return opts, err
			}
			opts.Tag = v
		case "--provider":
			v, err := take()
			if err != nil {
				return opts, err
			}
			opts.Provider = v
		case "--offset":
			v, err := take()
			if err != nil {
				return opts, err
			}
			n, err := strconv.Atoi(v)
			if err != nil || n < 0 {
				return opts, fmt.Errorf("invalid --offset: %s", v)
			}
			opts.Offset = n
		case "--limit":
			v, err := take()
			if err != nil {
				return opts, err
			}
			n, err := strconv.Atoi(v)
			if err != nil || n < 1 || n > 1048576 {
				return opts, fmt.Errorf("invalid --limit: %s", v)
			}
			opts.Limit = n
		case "-mode", "--mode", "--permission-mode":
			v, err := take()
			if err != nil {
				return opts, err
			}
			if v != "build" && v != "plan" {
				return opts, fmt.Errorf("invalid %s: %s", flagName, v)
			}
			opts.PermissionMode = v
		case "--approval-policy":
			v, err := take()
			if err != nil {
				return opts, err
			}
			if v != "ask" && v != "never" {
				return opts, fmt.Errorf("invalid --approval-policy: %s", v)
			}
			opts.ApprovalPolicy = v
		case "--delivery":
			v, err := take()
			if err != nil {
				return opts, err
			}
			if v != "steer" && v != "queue" {
				return opts, fmt.Errorf("invalid --delivery: %s", v)
			}
			opts.Delivery = v
		case "--format":
			v, err := take()
			if err != nil {
				return opts, err
			}
			if v != "json" && v != "jsonl" && v != "otel" {
				return opts, fmt.Errorf("invalid --format: %s", v)
			}
			opts.Format = v
		case "--timeout-ms":
			v, err := take()
			if err != nil {
				return opts, err
			}
			n, err := strconv.Atoi(v)
			if err != nil || n <= 0 {
				return opts, fmt.Errorf("invalid --timeout-ms: %s", v)
			}
			opts.TimeoutMs = n
		default:
			if strings.HasPrefix(raw, "-") {
				return opts, fmt.Errorf("unknown flag: %s", raw)
			}
			positional = append(positional, raw)
		}
	}
	if (opts.Command == "headless" || opts.Command == "run") && len(positional) > 0 {
		opts.Task = strings.Join(positional, " ")
	}
	if opts.Command == "auth" {
		if len(positional) > 0 {
			opts.Subcommand = positional[0]
		} else {
			opts.Subcommand = "list"
		}
		if len(positional) > 1 {
			opts.Provider = positional[1]
		}
	}
	return opts, nil
}

func extractAssistantTextFromEvent(ev SessionEvent) string {
	var data struct {
		Message struct {
			Content []struct {
				Type string `json:"type"`
				Text string `json:"text"`
			} `json:"content"`
		} `json:"message"`
	}
	if err := json.Unmarshal(ev.Data, &data); err != nil {
		return ""
	}
	var b strings.Builder
	for _, blk := range data.Message.Content {
		if blk.Type == "text" {
			b.WriteString(blk.Text)
		}
	}
	return b.String()
}

func runHeadlessCLI(ctx context.Context, c *Client, opts cliOptions, stdout, stderr io.Writer) int {
	if strings.TrimSpace(opts.Task) == "" {
		fmt.Fprint(stderr, formatHelp("headless"))
		return 2
	}
	sid := opts.SessionID
	if sid == "" {
		created, err := c.CreateSession(ctx, "")
		if err != nil {
			fmt.Fprintf(stderr, "[ruyi] %v\n", err)
			return 1
		}
		sid = created
	} else {
		code, err := c.GetSession(ctx, sid)
		if err != nil {
			fmt.Fprintf(stderr, "[ruyi] %v\n", err)
			return 1
		}
		if code == 404 {
			if _, err := c.CreateSession(ctx, sid); err != nil {
				fmt.Fprintf(stderr, "[ruyi] %v\n", err)
				return 1
			}
		}
	}
	if opts.PermissionMode != "" || opts.ApprovalPolicy != "" {
		body := map[string]any{}
		if opts.PermissionMode != "" {
			body["preset"] = opts.PermissionMode
		}
		if opts.ApprovalPolicy != "" {
			body["approval"] = opts.ApprovalPolicy
		}
		if err := c.doJSON(ctx, "POST", "/sessions/"+url.PathEscape(sid)+"/mode", body, nil); err != nil {
			fmt.Fprintf(stderr, "[ruyi] %v\n", err)
			return 1
		}
	}
	existing, err := c.GetEventsAfter(ctx, sid, -1)
	if err != nil {
		fmt.Fprintf(stderr, "[ruyi] %v\n", err)
		return 1
	}
	cursor := -1
	for _, ev := range existing {
		if ev.Seq > cursor {
			cursor = ev.Seq
		}
	}

	sCtx, cancel := context.WithTimeout(ctx, time.Duration(opts.TimeoutMs)*time.Millisecond)
	defer cancel()

	type streamResult struct {
		lastText string
		reason   string
		err      error
	}
	done := make(chan streamResult, 1)
	go func() {
		lastText := ""
		reason := "eof"
		err := c.Subscribe(sCtx, sid, cursor, func(ev SessionEvent) {
			if opts.JSON {
				b, _ := json.Marshal(ev)
				fmt.Fprintln(stdout, string(b))
			}
			if ev.Type == "assistant/message" {
				if txt := extractAssistantTextFromEvent(ev); txt != "" {
					lastText = txt
				}
			}
			if ev.Type == "turn/end" {
				var d struct {
					Reason string `json:"reason"`
				}
				_ = json.Unmarshal(ev.Data, &d)
				if d.Reason != "" {
					reason = d.Reason
				} else {
					reason = "completed"
				}
				cancel()
			}
		})
		done <- streamResult{lastText: lastText, reason: reason, err: err}
	}()

	if err := c.SendPrompt(ctx, sid, opts.Task, opts.Delivery); err != nil {
		cancel()
		fmt.Fprintf(stderr, "[ruyi] %v\n", err)
		return 1
	}

	res := <-done
	if res.reason == "eof" && sCtx.Err() == context.DeadlineExceeded {
		fmt.Fprintf(stderr, "[ruyi] session=%s timed out after %dms\n", sid, opts.TimeoutMs)
		return 124
	}
	if !opts.JSON && res.lastText != "" {
		fmt.Fprintln(stdout, res.lastText)
	}
	fmt.Fprintf(stderr, "[ruyi] session=%s turn/end=%s\n", sid, res.reason)
	if res.reason == "completed" {
		return 0
	}
	return 1
}

func dispatchCLI(ctx context.Context, argv []string, stdin io.Reader, stdout, stderr io.Writer) int {
	opts, err := parseCLIArgs(argv)
	if err != nil {
		fmt.Fprintf(stderr, "[ruyi] %v\n", err)
		return 2
	}
	if opts.Version && !opts.Help {
		fmt.Fprintln(stdout, ruyiVersion)
		return 0
	}
	if opts.Help {
		topic := opts.Command
		if opts.Command == "help" {
			topic = opts.Subcommand
		}
		fmt.Fprint(stdout, formatHelp(topic))
		return 0
	}
	if opts.Command == "auth" {
		return runAuthCLI(opts.Subcommand, opts.Provider, opts.APIKey, opts.JSON, "", stdin, stdout, stderr)
	}
	if opts.Command == "update" || opts.Command == "upgrade" {
		return runUpdateCLI(updateOptions{Tag: opts.Tag, CheckOnly: opts.Check, AsJSON: opts.JSON}, stdout, stderr)
	}
	if opts.Command == "tui" {
		return runTUI(ctx, opts.URL, opts.Token, opts.SessionID, opts.PermissionMode)
	}

	client := NewClient(opts.URL)
	client.Token = opts.Token

	switch opts.Command {
	case "headless", "run":
		return runHeadlessCLI(ctx, client, opts, stdout, stderr)
	case "health", "status":
		raw, err := client.GetHealth(ctx)
		if err != nil {
			fmt.Fprintf(stderr, "[ruyi] %v\n", err)
			return 1
		}
		fmt.Fprintln(stdout, string(raw))
		return 0
	case "sessions":
		raw, err := client.GetRaw(ctx, "/sessions")
		if err != nil {
			fmt.Fprintf(stderr, "[ruyi] %v\n", err)
			return 1
		}
		fmt.Fprintln(stdout, string(raw))
		return 0
	case "providers":
		def, list, err := client.ListProviders(ctx)
		if err != nil {
			fmt.Fprintf(stderr, "[ruyi] %v\n", err)
			return 1
		}
		if opts.JSON {
			b, _ := json.MarshalIndent(map[string]any{"defaultModel": def, "providers": list}, "", "  ")
			fmt.Fprintln(stdout, string(b))
			return 0
		}
		fmt.Fprintf(stdout, "default: %s\n", def)
		for _, p := range list {
			state := "missing key"
			if p.Configured {
				state = "ready (" + p.AuthSource + ")"
			}
			fmt.Fprintf(stdout, "  %-14s %-18s models=%-3d %s\n", p.ID, state, p.ModelCount, p.BaseURL)
		}
		return 0
	case "models":
		def, list, err := client.ListModelsFiltered(ctx, opts.Provider)
		if err != nil {
			fmt.Fprintf(stderr, "[ruyi] %v\n", err)
			return 1
		}
		if opts.JSON {
			b, _ := json.MarshalIndent(map[string]any{"defaultModel": def, "models": list}, "", "  ")
			fmt.Fprintln(stdout, string(b))
			return 0
		}
		fmt.Fprintf(stdout, "default: %s\n", def)
		for _, m := range list {
			var flags []string
			if m.Configured {
				flags = append(flags, "ready")
			} else {
				flags = append(flags, "no-key")
			}
			if m.Reasoning {
				flags = append(flags, "reasoning")
			}
			if m.ToolCall {
				flags = append(flags, "tools")
			}
			fmt.Fprintf(stdout, "  %-36s ctx=%-9d [%s]\n", m.ID, m.ContextLimit, strings.Join(flags, ","))
		}
		return 0
	case "metrics", "export":
		if opts.SessionID == "" {
			fmt.Fprintln(stderr, "[ruyi] --session-id is required")
			return 2
		}
		id := url.PathEscape(opts.SessionID)
		path := "/sessions/" + id + "/export?format=" + url.QueryEscape(opts.Format)
		if opts.Command == "metrics" && opts.Format == "json" {
			path = "/sessions/" + id + "/metrics"
		}
		raw, err := client.GetRaw(ctx, path)
		if err != nil {
			fmt.Fprintf(stderr, "[ruyi] %v\n", err)
			return 1
		}
		fmt.Fprintln(stdout, string(raw))
		return 0
	case "jobs":
		if opts.SessionID == "" {
			fmt.Fprintln(stderr, "[ruyi] --session-id is required")
			return 2
		}
		raw, err := client.GetRaw(ctx, "/sessions/"+url.PathEscape(opts.SessionID)+"/jobs")
		if err != nil {
			fmt.Fprintf(stderr, "[ruyi] %v\n", err)
			return 1
		}
		fmt.Fprintln(stdout, string(raw))
		return 0
	case "job-output":
		if opts.SessionID == "" || opts.JobID == "" {
			fmt.Fprintln(stderr, "[ruyi] --session-id and --job-id are required")
			return 2
		}
		out, err := client.GetJobOutput(ctx, opts.SessionID, opts.JobID, opts.Offset, opts.Limit)
		if err != nil {
			fmt.Fprintf(stderr, "[ruyi] %v\n", err)
			return 1
		}
		if opts.JSON {
			b, _ := json.MarshalIndent(out, "", "  ")
			fmt.Fprintln(stdout, string(b))
		} else {
			fmt.Fprint(stdout, out.Content)
		}
		return 0
	case "job-input":
		if opts.SessionID == "" || opts.JobID == "" || !opts.HasData {
			fmt.Fprintln(stderr, "[ruyi] --session-id, --job-id, and --data are required")
			return 2
		}
		if err := client.SendJobInput(ctx, opts.SessionID, opts.JobID, opts.Data); err != nil {
			fmt.Fprintf(stderr, "[ruyi] %v\n", err)
			return 1
		}
		fmt.Fprintf(stdout, "{\"ok\":true,\"jobId\":%q,\"bytes\":%d}\n", opts.JobID, len(opts.Data))
		return 0
	case "job-kill":
		if opts.SessionID == "" || opts.JobID == "" {
			fmt.Fprintln(stderr, "[ruyi] --session-id and --job-id are required")
			return 2
		}
		if err := client.KillJob(ctx, opts.SessionID, opts.JobID); err != nil {
			fmt.Fprintf(stderr, "[ruyi] %v\n", err)
			return 1
		}
		fmt.Fprintf(stdout, "{\"ok\":true,\"jobId\":%q,\"killed\":true}\n", opts.JobID)
		return 0
	case "approvals", "questions", "snapshots", "reverts":
		if opts.SessionID == "" {
			fmt.Fprintln(stderr, "[ruyi] --session-id is required")
			return 2
		}
		raw, err := client.GetRaw(ctx, "/sessions/"+url.PathEscape(opts.SessionID)+"/"+opts.Command)
		if err != nil {
			fmt.Fprintf(stderr, "[ruyi] %v\n", err)
			return 1
		}
		fmt.Fprintln(stdout, string(raw))
		return 0
	case "approve":
		if opts.SessionID == "" || opts.ApprovalID == "" || opts.Decision == "" {
			fmt.Fprintln(stderr, "[ruyi] --session-id, --approval-id, and --decision are required")
			return 2
		}
		var rule *SavedRule
		if opts.SaveRule {
			list, err := client.ListApprovals(ctx, opts.SessionID)
			if err != nil {
				fmt.Fprintf(stderr, "[ruyi] %v\n", err)
				return 1
			}
			for _, a := range list {
				if a.ApprovalID == opts.ApprovalID {
					rule = a.SuggestedRule
					break
				}
			}
			if rule == nil {
				fmt.Fprintln(stderr, "[ruyi] approval has no suggestedRule to save")
				return 1
			}
		}
		if err := client.RespondApproval(ctx, opts.SessionID, opts.ApprovalID, opts.Decision, rule); err != nil {
			fmt.Fprintf(stderr, "[ruyi] %v\n", err)
			return 1
		}
		b, _ := json.Marshal(map[string]any{"ok": true, "approvalId": opts.ApprovalID, "decision": opts.Decision})
		fmt.Fprintln(stdout, string(b))
		return 0
	case "answer":
		if opts.SessionID == "" || opts.QuestionID == "" || opts.Answer == "" {
			fmt.Fprintln(stderr, "[ruyi] --session-id, --question-id, and --answer are required")
			return 2
		}
		if err := client.AnswerQuestion(ctx, opts.SessionID, opts.QuestionID, opts.Answer); err != nil {
			fmt.Fprintf(stderr, "[ruyi] %v\n", err)
			return 1
		}
		b, _ := json.Marshal(map[string]any{"ok": true, "questionId": opts.QuestionID})
		fmt.Fprintln(stdout, string(b))
		return 0
	case "revert-stage":
		if opts.SessionID == "" || (opts.TargetSeq < 0 && opts.SnapshotID == "") {
			fmt.Fprintln(stderr, "[ruyi] --session-id and --target-seq (or --snapshot-id) are required")
			return 2
		}
		if err := client.StageRevert(ctx, opts.SessionID, opts.TargetSeq, opts.SnapshotID); err != nil {
			fmt.Fprintf(stderr, "[ruyi] %v\n", err)
			return 1
		}
		b, _ := json.Marshal(map[string]any{"ok": true, "targetSeq": opts.TargetSeq})
		fmt.Fprintln(stdout, string(b))
		return 0
	case "revert-commit", "revert-cancel":
		if opts.SessionID == "" || opts.TargetSeq < 0 {
			fmt.Fprintln(stderr, "[ruyi] --session-id and --target-seq are required")
			return 2
		}
		var err error
		if opts.Command == "revert-commit" {
			err = client.CommitRevert(ctx, opts.SessionID, opts.TargetSeq)
		} else {
			err = client.CancelRevert(ctx, opts.SessionID, opts.TargetSeq)
		}
		if err != nil {
			fmt.Fprintf(stderr, "[ruyi] %v\n", err)
			return 1
		}
		b, _ := json.Marshal(map[string]any{"ok": true, "targetSeq": opts.TargetSeq})
		fmt.Fprintln(stdout, string(b))
		return 0
	default:
		fmt.Fprintf(stderr, "[ruyi] unknown command: %s\nRun \"ruyi --help\" for usage.\n", opts.Command)
		return 2
	}
}
