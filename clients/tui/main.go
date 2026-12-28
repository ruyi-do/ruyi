package main

import (
	"bufio"
	"context"
	"flag"
	"fmt"
	"os"
	"os/signal"
	"syscall"
)

const tuiVersion = "0.1.1"

func main() {
	defaultURL := os.Getenv("RUYI_HOST_URL")
	if defaultURL == "" {
		defaultURL = "http://127.0.0.1:8787"
	}
	hostURL := flag.String("url", defaultURL, "Ruyi host HTTP URL (env: RUYI_HOST_URL)")
	token := flag.String("token", os.Getenv("RUYI_CLIENT_TOKEN"), "Optional Bearer client token (env: RUYI_CLIENT_TOKEN)")
	sessionID := flag.String("session", "", "Existing session ID (empty creates a new session)")
	mode := flag.String("mode", "", "Initial preset: build or plan")
	showVersion := flag.Bool("version", false, "Print version and exit")
	flag.Usage = func() {
		fmt.Fprintf(os.Stderr, "ruyi-tui %s - Interactive terminal UI for Ruyi\n\n", tuiVersion)
		fmt.Fprintf(os.Stderr, "Usage:\n  ruyi-tui [options]\n\nOptions:\n")
		flag.PrintDefaults()
		fmt.Fprintf(os.Stderr, "\nInteractive commands:\n")
		fmt.Fprintf(os.Stderr, "  /help               Toggle inline command help\n")
		fmt.Fprintf(os.Stderr, "  /mode <build|plan>  Switch or toggle build | plan preset\n")
		fmt.Fprintf(os.Stderr, "  /models             Toggle available provider/model list\n")
		fmt.Fprintf(os.Stderr, "  /model <id>         Switch session model route (provider/model)\n")
		fmt.Fprintf(os.Stderr, "  /queue <text>       Queue a prompt for the next turn boundary\n")
		fmt.Fprintf(os.Stderr, "  /sessions           Toggle session list\n")
		fmt.Fprintf(os.Stderr, "  /switch <sessionId> Attach to another session\n")
		fmt.Fprintf(os.Stderr, "  /fork [childId]     Fork current session\n")
		fmt.Fprintf(os.Stderr, "  /compact            Compact conversation context\n")
		fmt.Fprintf(os.Stderr, "  /interrupt          Cancel pending admitted inputs\n")
		fmt.Fprintf(os.Stderr, "  /answer <text>      Answer the active pending question\n")
		fmt.Fprintf(os.Stderr, "  /jobs               Toggle background jobs panel\n")
		fmt.Fprintf(os.Stderr, "  /output <jobId>     Inspect job stdout/stderr output\n")
		fmt.Fprintf(os.Stderr, "  /input <jid> <text> Send stdin line to an interactive PTY job\n")
		fmt.Fprintf(os.Stderr, "  /kill <jobId>       Terminate a running background job\n")
		fmt.Fprintf(os.Stderr, "  /rules              Toggle saved permission rules\n")
		fmt.Fprintf(os.Stderr, "  /unrule <ruleId>    Remove a saved permission rule\n")
		fmt.Fprintf(os.Stderr, "  /undo / /redo / /commit-revert   Manage snapshot reverts\n")
		fmt.Fprintf(os.Stderr, "  /clear / /quit      Clear local view or exit\n")
		fmt.Fprintf(os.Stderr, "\nKeys:\n")
		fmt.Fprintf(os.Stderr, "  o / a / r           Approve once / allow always (save rule) / reject\n")
		fmt.Fprintf(os.Stderr, "  Ctrl+P / Ctrl+J / Ctrl+R / Ctrl+Z / Ctrl+Y / Ctrl+X / Ctrl+C\n")
	}
	flag.Parse()
	if *showVersion {
		fmt.Println(tuiVersion)
		return
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	client := NewClient(*hostURL)
	client.Token = *token
	sid := *sessionID
	if sid == "" {
		created, err := client.CreateSession(ctx, "")
		if err != nil {
			fmt.Fprintf(os.Stderr, "failed to create session: %v\n", err)
			os.Exit(1)
		}
		sid = created
	}
	if *mode == "build" || *mode == "plan" {
		if err := client.SetMode(ctx, sid, *mode); err != nil {
			fmt.Fprintf(os.Stderr, "failed to set mode: %v\n", err)
		}
	}

	model := NewModel(sid)
	msgs := make(chan Msg, 64)
	var subCancel context.CancelFunc
	subscribe := func(target string) {
		if subCancel != nil {
			subCancel()
		}
		var subCtx context.Context
		subCtx, subCancel = context.WithCancel(ctx)
		go func(s string) {
			msgs <- ConnectedMsg{Connected: true}
			_ = client.Subscribe(subCtx, s, -1, func(ev SessionEvent) {
				if subCtx.Err() != nil {
					return
				}
				msgs <- EventMsg{Event: ev}
			})
			if subCtx.Err() == nil {
				msgs <- ConnectedMsg{Connected: false}
			}
		}(target)
	}
	defer func() {
		if subCancel != nil {
			subCancel()
		}
	}()
	subscribe(sid)

	go func() {
		scanner := bufio.NewScanner(os.Stdin)
		scanner.Buffer(make([]byte, 64*1024), 1024*1024)
		for scanner.Scan() {
			msgs <- SubmitLineMsg{Line: scanner.Text()}
		}
	}()

	refresh := func(target string) {
		if pol, err := client.GetPolicy(ctx, target); err == nil {
			model, _ = Update(model, PolicyMsg{Policy: pol})
		}
		if met, err := client.GetMetrics(ctx, target); err == nil {
			model, _ = Update(model, MetricsMsg{Metrics: met})
		}
		if approvals, err := client.ListApprovals(ctx, target); err == nil {
			model, _ = Update(model, ApprovalListMsg{Approvals: approvals})
		}
		if questions, err := client.ListQuestions(ctx, target); err == nil {
			model, _ = Update(model, QuestionListMsg{Questions: questions})
		}
		if jobs, err := client.ListJobs(ctx, target); err == nil {
			model, _ = Update(model, JobListMsg{Jobs: jobs})
		}
	}

	fmt.Print(View(model))
	for {
		select {
		case <-ctx.Done():
			return
		case msg := <-msgs:
			var actions []Action
			model, actions = Update(model, msg)
			needRefresh := false
			switch v := msg.(type) {
			case ConnectedMsg:
				needRefresh = v.Connected
			case EventMsg:
				switch v.Event.Type {
				case "turn/end", "policy/set", "permission/rule-removed", "approval/asked", "question/asked", "job/started", "job/exited", "job/killed":
					needRefresh = true
				}
			}
			for _, act := range actions {
				var err error
				needRefresh = true
				switch act.Kind {
				case "send-prompt":
					err = client.SendPrompt(ctx, sid, act.Text, act.Delivery)
				case "set-mode":
					err = client.SetMode(ctx, sid, act.Preset)
				case "list-models":
					var def string
					var list []ModelSummary
					def, list, err = client.ListModels(ctx)
					if err == nil {
						model, _ = Update(model, ModelListMsg{DefaultModel: def, Models: list})
					}
					needRefresh = false
				case "set-model":
					err = client.SetModel(ctx, sid, act.Model)
					if err == nil {
						model.Notice = "model route set to " + act.Model
					}
				case "approve":
					err = client.RespondApproval(ctx, sid, act.ApprovalID, act.Decision, act.SavedRule)
				case "answer":
					err = client.AnswerQuestion(ctx, sid, act.QuestionID, act.Text)
				case "kill-job":
					err = client.KillJob(ctx, sid, act.JobID)
				case "job-output":
					var out JobOutput
					out, err = client.GetJobOutput(ctx, sid, act.JobID, 0, 16384)
					if err == nil {
						model, _ = Update(model, JobOutputMsg{Output: out})
					}
					needRefresh = false
				case "job-input":
					err = client.SendJobInput(ctx, sid, act.JobID, act.Text)
					if err == nil {
						model.Notice = "sent input to " + act.JobID
					}
				case "list-sessions":
					var list []SessionSummary
					list, err = client.ListSessions(ctx)
					if err == nil {
						model, _ = Update(model, SessionListMsg{Sessions: list})
					}
					needRefresh = false
				case "switch-session":
					sid = act.SessionID
					model = NewModel(sid)
					model.Notice = "switched to " + sid
					subscribe(sid)
				case "fork-session":
					var child string
					child, err = client.ForkSession(ctx, sid, act.SessionID)
					if err == nil {
						model.Notice = "forked session " + child + " (use /switch " + child + ")"
					}
				case "compact":
					err = client.Compact(ctx, sid)
					if err == nil {
						model.Notice = "compaction applied"
					}
				case "interrupt":
					var count int
					count, err = client.Interrupt(ctx, sid)
					if err == nil {
						model.Notice = fmt.Sprintf("interrupted (%d pending inputs cancelled)", count)
					}
				case "remove-rule":
					err = client.RemoveRule(ctx, sid, act.RuleID)
					if err == nil {
						model.Notice = "removed rule " + act.RuleID
					}
				case "undo":
					err = client.StageRevert(ctx, sid, act.TargetSeq)
				case "redo":
					err = client.CancelRevert(ctx, sid, act.TargetSeq)
				case "commit-revert":
					err = client.CommitRevert(ctx, sid, act.TargetSeq)
					if err == nil {
						model.Notice = "revert committed"
					}
				case "quit":
					return
				}
				if err != nil {
					model.Notice = err.Error()
				}
			}
			if needRefresh {
				refresh(sid)
			}
			fmt.Print("\x1b[2J\x1b[H" + View(model))
		}
	}
}
