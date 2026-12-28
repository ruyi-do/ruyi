package main

import (
	"bufio"
	"context"
	"flag"
	"fmt"
	"os"
	"os/signal"
	"strings"
	"syscall"
)

func main() {
	hostURL := flag.String("url", "http://127.0.0.1:8787", "Ruyi host HTTP URL")
	token := flag.String("token", os.Getenv("RUYI_CLIENT_TOKEN"), "Optional Bearer client token")
	sessionID := flag.String("session", "", "Existing session ID (empty creates a new session)")
	mode := flag.String("mode", "", "Initial preset: build or plan")
	flag.Parse()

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

	go func() {
		msgs <- ConnectedMsg{Connected: true}
		_ = client.Subscribe(ctx, sid, -1, func(ev SessionEvent) {
			msgs <- EventMsg{Event: ev}
		})
		msgs <- ConnectedMsg{Connected: false}
	}()

	go func() {
		scanner := bufio.NewScanner(os.Stdin)
		for scanner.Scan() {
			line := scanner.Text()
			if strings.HasPrefix(line, "/mode ") {
				msgs <- KeyMsg{Key: "ctrl+p"}
				continue
			}
			if line == "/undo" {
				msgs <- KeyMsg{Key: "ctrl+z"}
				continue
			}
			if line == "/redo" {
				msgs <- KeyMsg{Key: "ctrl+y"}
				continue
			}
			if line == "/rules" {
				msgs <- KeyMsg{Key: "ctrl+r"}
				continue
			}
			if line == "/jobs" {
				msgs <- KeyMsg{Key: "ctrl+j"}
				continue
			}
			if strings.HasPrefix(line, "/queue ") {
				for _, r := range strings.TrimPrefix(line, "/queue ") {
					msgs <- KeyMsg{Key: string(r)}
				}
				msgs <- KeyMsg{Key: "ctrl+x"}
				msgs <- KeyMsg{Key: "enter"}
				continue
			}
			if line == "o" || line == "a" || line == "r" {
				msgs <- KeyMsg{Key: line}
				continue
			}
			for _, r := range line {
				msgs <- KeyMsg{Key: string(r)}
			}
			msgs <- KeyMsg{Key: "enter"}
		}
	}()

	fmt.Print(View(model))
	for {
		select {
		case <-ctx.Done():
			return
		case msg := <-msgs:
			var actions []Action
			model, actions = Update(model, msg)
			for _, act := range actions {
				var err error
				switch act.Kind {
				case "send-prompt":
					err = client.SendPrompt(ctx, sid, act.Text, act.Delivery)
				case "set-mode":
					err = client.SetMode(ctx, sid, act.Preset)
				case "approve":
					err = client.RespondApproval(ctx, sid, act.ApprovalID, act.Decision, act.SavedRule)
				case "answer":
					err = client.AnswerQuestion(ctx, sid, act.QuestionID, act.Text)
				case "kill-job":
					err = client.KillJob(ctx, sid, act.JobID)
				case "undo":
					err = client.StageRevert(ctx, sid, act.TargetSeq)
				case "redo":
					err = client.CancelRevert(ctx, sid, act.TargetSeq)
				case "quit":
					return
				}
				if err != nil {
					model.Notice = err.Error()
				}
			}
			if pol, err := client.GetPolicy(ctx, sid); err == nil {
				model, _ = Update(model, PolicyMsg{Policy: pol})
			}
			if met, err := client.GetMetrics(ctx, sid); err == nil {
				model, _ = Update(model, MetricsMsg{Metrics: met})
			}
			if approvals, err := client.ListApprovals(ctx, sid); err == nil {
				model, _ = Update(model, ApprovalListMsg{Approvals: approvals})
			}
			if questions, err := client.ListQuestions(ctx, sid); err == nil {
				model, _ = Update(model, QuestionListMsg{Questions: questions})
			}
			if jobs, err := client.ListJobs(ctx, sid); err == nil {
				model, _ = Update(model, JobListMsg{Jobs: jobs})
			}
			fmt.Print("\x1b[2J\x1b[H" + View(model))
		}
	}
}
