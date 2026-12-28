package main

import (
	"bufio"
	"context"
	"fmt"
	"os"
	"os/signal"
	"syscall"
)

func main() {
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	os.Exit(dispatchCLI(ctx, os.Args[1:], os.Stdin, os.Stdout, os.Stderr))
}

func runTUI(ctx context.Context, hostURL, token, sessionID, mode string) int {
	client := NewClient(hostURL)
	client.Token = token
	sid := sessionID
	if sid == "" {
		created, err := client.CreateSession(ctx, "")
		if err != nil {
			fmt.Fprintf(os.Stderr, "failed to create session: %v\n", err)
			return 1
		}
		sid = created
	}
	if mode == "build" || mode == "plan" {
		if err := client.SetMode(ctx, sid, mode); err != nil {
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
			return 0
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
					err = client.StageRevert(ctx, sid, act.TargetSeq, act.SnapshotID)
				case "redo":
					err = client.CancelRevert(ctx, sid, act.TargetSeq)
				case "commit-revert":
					err = client.CommitRevert(ctx, sid, act.TargetSeq)
					if err == nil {
						model.Notice = "revert committed"
					}
				case "quit":
					return 0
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
