package main

import (
	"encoding/json"
	"fmt"
	"strings"
)

const maxVisibleCards = 24

// Card is a rendered timeline entry projected from host SSE events.
type Card struct {
	Seq   int
	Kind  string // user | assistant | reasoning | tool | system | approval | error
	Title string
	Body  string
}

// Msg represents an MVU message handled by Update.
type Msg interface{}

type EventMsg struct{ Event SessionEvent }
type ApprovalListMsg struct{ Approvals []PendingApproval }
type QuestionListMsg struct{ Questions []PendingQuestion }
type JobListMsg struct{ Jobs []JobRecord }
type JobOutputMsg struct{ Output JobOutput }
type SessionListMsg struct{ Sessions []SessionSummary }
type ModelListMsg struct {
	DefaultModel string
	Models       []ModelSummary
}
type PolicyMsg struct{ Policy PolicyView }
type MetricsMsg struct{ Metrics MetricsSummary }
type ConnectedMsg struct{ Connected bool }
type SubmitLineMsg struct{ Line string }
type KeyMsg struct{ Key string }

// Action is a side effect requested by Update for the runtime loop to execute.
type Action struct {
	Kind       string // send-prompt | set-mode | set-model | list-models | approve | answer | kill-job | job-output | job-input | list-sessions | switch-session | fork-session | compact | interrupt | remove-rule | undo | redo | commit-revert | quit
	Text       string
	Delivery   string
	Preset     string
	Model      string
	SessionID  string
	ApprovalID string
	QuestionID string
	JobID      string
	RuleID     string
	Decision   string // allow | deny | cancel
	SavedRule  *SavedRule
	TargetSeq  int
	SnapshotID string
}

// Model holds pure view state for the TUI (no durable session store, §8.1).
type Model struct {
	SessionID        string
	Connected        bool
	TurnRunning      bool
	LastSeq          int
	Preset           string // build | plan
	ApprovalPolicy   string // ask | never
	ActiveModel      string
	Turn             int
	Step             int
	InputTokens      int
	CacheHitRate     float64
	TotalCostUSD     float64
	Cards            []Card
	SavedRules       []SavedRule
	PendingApprovals []PendingApproval
	PendingQuestions []PendingQuestion
	Jobs             []JobRecord
	ActiveJobOutput  *JobOutput
	Sessions         []SessionSummary
	Models           []ModelSummary
	Input            string
	QueueArmed       bool // Ctrl+X pressed before Enter => queue delivery
	ShowHelp         bool
	ShowRules        bool
	ShowJobs         bool
	ShowSessions     bool
	ShowModels       bool
	StagedRevertSeq  *int
	LastPreSnapSeq   *int
	LastPreSnapID    string
	Notice           string
}

// NewModel creates the initial view model.
func NewModel(sessionID string) Model {
	return Model{
		SessionID:      sessionID,
		LastSeq:        -1,
		Preset:         "build",
		ApprovalPolicy: "ask",
	}
}

// Update advances the MVU model deterministically and returns optional actions.
func Update(m Model, msg Msg) (Model, []Action) {
	switch v := msg.(type) {
	case ConnectedMsg:
		m.Connected = v.Connected
		return m, nil

	case PolicyMsg:
		if v.Policy.Preset != "" {
			m.Preset = v.Policy.Preset
		}
		if v.Policy.Approval != "" {
			m.ApprovalPolicy = v.Policy.Approval
		}
		if v.Policy.Route != "" {
			m.ActiveModel = v.Policy.Route
		}
		if len(v.Policy.Rules) > 0 {
			m.SavedRules = v.Policy.Rules
		} else {
			m.SavedRules = v.Policy.SavedRules
		}
		return m, nil

	case MetricsMsg:
		m.Turn = v.Metrics.Quality.Turns
		m.Step = v.Metrics.Quality.Steps
		m.InputTokens = v.Metrics.Cache.InputTokens
		m.CacheHitRate = v.Metrics.Cache.HitRate
		m.TotalCostUSD = v.Metrics.Cost.TotalUSD
		return m, nil

	case ApprovalListMsg:
		m.PendingApprovals = v.Approvals
		return m, nil

	case QuestionListMsg:
		m.PendingQuestions = v.Questions
		return m, nil

	case JobListMsg:
		m.Jobs = v.Jobs
		return m, nil

	case JobOutputMsg:
		out := v.Output
		m.ActiveJobOutput = &out
		m.ShowJobs = true
		return m, nil

	case SessionListMsg:
		m.Sessions = v.Sessions
		m.ShowSessions = true
		return m, nil

	case ModelListMsg:
		m.Models = v.Models
		if m.ActiveModel == "" && v.DefaultModel != "" {
			m.ActiveModel = v.DefaultModel
		}
		m.ShowModels = true
		return m, nil

	case EventMsg:
		ev := v.Event
		if ev.Seq <= m.LastSeq {
			return m, nil
		}
		m.LastSeq = ev.Seq
		m = applyEvent(m, ev)
		return m, nil

	case SubmitLineMsg:
		line := strings.TrimSpace(v.Line)
		if line == "" {
			return m, nil
		}
		if len(m.PendingApprovals) > 0 && (line == "o" || line == "a" || line == "r") {
			return handleKey(m, line)
		}
		m.Input = line
		return handleKey(m, "enter")

	case KeyMsg:
		return handleKey(m, v.Key)
	}
	return m, nil
}

func applyEvent(m Model, ev SessionEvent) Model {
	var data map[string]any
	_ = json.Unmarshal(ev.Data, &data)
	switch ev.Type {
	case "turn/start":
		m.TurnRunning = true
		if t, ok := data["turn"].(float64); ok {
			m.Turn = int(t)
		}
		m.Cards = append(m.Cards, Card{Seq: ev.Seq, Kind: "system", Title: "turn/start", Body: fmt.Sprintf("turn %d", m.Turn)})
	case "turn/end":
		m.TurnRunning = false
		reason, _ := data["reason"].(string)
		if reason == "" {
			reason = "completed"
		}
		m.Cards = append(m.Cards, Card{Seq: ev.Seq, Kind: "system", Title: "turn/end", Body: reason})
	case "step/start":
		if s, ok := data["step"].(float64); ok {
			m.Step = int(s)
		}
	case "user/message":
		m.Cards = append(m.Cards, Card{Seq: ev.Seq, Kind: "user", Title: "user", Body: extractBlocksText(data, "content")})
	case "assistant/message":
		if msgObj, ok := data["message"].(map[string]any); ok {
			reasoning := extractBlocksByType(msgObj, "content", "reasoning", "thinking")
			if reasoning != "" {
				m.Cards = append(m.Cards, Card{Seq: ev.Seq, Kind: "reasoning", Title: "reasoning", Body: reasoning})
			}
			text := extractBlocksByType(msgObj, "content", "text", "text")
			if text != "" {
				m.Cards = append(m.Cards, Card{Seq: ev.Seq, Kind: "assistant", Title: "assistant", Body: text})
			}
		}
	case "assistant/attempt":
		m.Cards = append(m.Cards, Card{Seq: ev.Seq, Kind: "error", Title: "assistant/attempt", Body: string(ev.Data)})
	case "tool/call":
		name, _ := data["name"].(string)
		args, _ := data["argumentsRaw"].(string)
		m.Cards = append(m.Cards, Card{Seq: ev.Seq, Kind: "tool", Title: "tool: " + name, Body: args})
	case "tool/result":
		m.Cards = append(m.Cards, Card{Seq: ev.Seq, Kind: "tool", Title: "tool/result", Body: string(ev.Data)})
	case "policy/set":
		key, _ := data["key"].(string)
		val, _ := data["value"].(string)
		if key == "preset" && val != "" {
			m.Preset = val
		} else if key == "approval" && val != "" {
			m.ApprovalPolicy = val
		} else if key == "route" && val != "" {
			m.ActiveModel = val
		}
	case "compaction/applied", "compaction/summary":
		body := "context compacted"
		if strategy, _ := data["strategy"].(string); strategy != "" {
			body = "context compacted (" + strategy + ")"
		}
		m.Cards = append(m.Cards, Card{Seq: ev.Seq, Kind: "system", Title: "compaction", Body: body})
	case "loop/tripped":
		rule, _ := data["rule"].(string)
		action, _ := data["action"].(string)
		m.Cards = append(m.Cards, Card{Seq: ev.Seq, Kind: "error", Title: "loop/tripped", Body: strings.TrimSpace(rule + " " + action)})
	case "snapshot/created":
		if phase, _ := data["phase"].(string); phase == "pre" {
			seq := ev.Seq
			m.LastPreSnapSeq = &seq
			if sid, _ := data["snapshotId"].(string); sid != "" {
				m.LastPreSnapID = sid
			}
		}
	case "revert/staged":
		if target, ok := data["targetSeq"].(float64); ok {
			seq := int(target)
			m.StagedRevertSeq = &seq
		}
	case "revert/committed", "revert/cancelled":
		m.StagedRevertSeq = nil
	case "approval/asked":
		m.Cards = append(m.Cards, Card{Seq: ev.Seq, Kind: "approval", Title: "approval/asked", Body: string(ev.Data)})
	case "question/asked":
		m.Cards = append(m.Cards, Card{Seq: ev.Seq, Kind: "system", Title: "question/asked", Body: string(ev.Data)})
	case "job/started":
		m.Cards = append(m.Cards, Card{Seq: ev.Seq, Kind: "system", Title: "job/started", Body: string(ev.Data)})
	case "job/exited":
		m.Cards = append(m.Cards, Card{Seq: ev.Seq, Kind: "system", Title: "job/exited", Body: string(ev.Data)})
	case "job/killed":
		m.Cards = append(m.Cards, Card{Seq: ev.Seq, Kind: "system", Title: "job/killed", Body: string(ev.Data)})
	}
	return m
}

func handleCommand(m Model, text string) (Model, []Action) {
	fields := strings.Fields(text)
	if len(fields) == 0 {
		return m, nil
	}
	cmd := fields[0]
	rest := strings.TrimSpace(strings.TrimPrefix(text, cmd))
	switch cmd {
	case "/help", "/?":
		m.ShowHelp = !m.ShowHelp
		return m, nil
	case "/clear":
		m.Cards = nil
		m.ActiveJobOutput = nil
		m.Notice = "view cleared (event log unchanged)"
		return m, nil
	case "/quit", "/exit":
		return m, []Action{{Kind: "quit"}}
	case "/mode":
		next := strings.ToLower(rest)
		if next == "" {
			if m.Preset == "plan" {
				next = "build"
			} else {
				next = "plan"
			}
		}
		if next != "build" && next != "plan" {
			m.Notice = "usage: /mode build|plan"
			return m, nil
		}
		m.Preset = next
		return m, []Action{{Kind: "set-mode", Preset: next}}
	case "/queue":
		if rest == "" {
			m.Notice = "usage: /queue <prompt>"
			return m, nil
		}
		return m, []Action{{Kind: "send-prompt", Text: rest, Delivery: "queue"}}
	case "/sessions":
		if m.ShowSessions && len(m.Sessions) > 0 {
			m.ShowSessions = false
			return m, nil
		}
		return m, []Action{{Kind: "list-sessions"}}
	case "/models":
		if m.ShowModels && len(m.Models) > 0 {
			m.ShowModels = false
			return m, nil
		}
		return m, []Action{{Kind: "list-models"}}
	case "/model":
		if rest == "" {
			return m, []Action{{Kind: "list-models"}}
		}
		m.ActiveModel = rest
		return m, []Action{{Kind: "set-model", Model: rest}}
	case "/switch":
		if rest == "" {
			m.Notice = "usage: /switch <sessionId>"
			return m, nil
		}
		return m, []Action{{Kind: "switch-session", SessionID: rest}}
	case "/fork":
		return m, []Action{{Kind: "fork-session", SessionID: rest}}
	case "/compact":
		return m, []Action{{Kind: "compact"}}
	case "/interrupt", "/stop":
		return m, []Action{{Kind: "interrupt"}}
	case "/rules":
		m.ShowRules = !m.ShowRules
		return m, nil
	case "/unrule":
		if rest == "" {
			m.Notice = "usage: /unrule <ruleId>"
			return m, nil
		}
		return m, []Action{{Kind: "remove-rule", RuleID: rest}}
	case "/jobs":
		m.ShowJobs = !m.ShowJobs
		return m, nil
	case "/output":
		if rest == "" {
			m.Notice = "usage: /output <jobId>"
			return m, nil
		}
		return m, []Action{{Kind: "job-output", JobID: rest}}
	case "/input":
		parts := strings.SplitN(rest, " ", 2)
		if len(parts) < 2 || parts[0] == "" {
			m.Notice = "usage: /input <jobId> <text>"
			return m, nil
		}
		return m, []Action{{Kind: "job-input", JobID: parts[0], Text: parts[1] + "\n"}}
	case "/kill":
		if rest == "" {
			m.Notice = "usage: /kill <jobId>"
			return m, nil
		}
		return m, []Action{{Kind: "kill-job", JobID: rest}}
	case "/answer":
		if len(m.PendingQuestions) == 0 {
			m.Notice = "no pending question"
			return m, nil
		}
		if rest == "" {
			m.Notice = "usage: /answer <text>"
			return m, nil
		}
		q := m.PendingQuestions[0]
		m.PendingQuestions = m.PendingQuestions[1:]
		return m, []Action{{Kind: "answer", QuestionID: q.QuestionID, Text: rest}}
	case "/undo":
		return handleKey(m, "ctrl+z")
	case "/redo":
		return handleKey(m, "ctrl+y")
	case "/commit-revert":
		if m.StagedRevertSeq == nil {
			m.Notice = "no staged revert to commit"
			return m, nil
		}
		return m, []Action{{Kind: "commit-revert", TargetSeq: *m.StagedRevertSeq}}
	default:
		m.Notice = fmt.Sprintf("unknown command: %s (try /help)", cmd)
		return m, nil
	}
}

func handleKey(m Model, key string) (Model, []Action) {
	if len(m.PendingApprovals) > 0 {
		current := m.PendingApprovals[0]
		switch key {
		case "o":
			m.PendingApprovals = m.PendingApprovals[1:]
			return m, []Action{{Kind: "approve", ApprovalID: current.ApprovalID, Decision: "allow"}}
		case "a":
			m.PendingApprovals = m.PendingApprovals[1:]
			return m, []Action{{Kind: "approve", ApprovalID: current.ApprovalID, Decision: "allow", SavedRule: current.SuggestedRule}}
		case "r":
			m.PendingApprovals = m.PendingApprovals[1:]
			return m, []Action{{Kind: "approve", ApprovalID: current.ApprovalID, Decision: "deny"}}
		}
	}

	switch key {
	case "ctrl+c":
		return m, []Action{{Kind: "quit"}}
	case "ctrl+x":
		m.QueueArmed = true
		m.Notice = "next Enter queues prompt"
		return m, nil
	case "ctrl+p":
		next := "plan"
		if m.Preset == "plan" {
			next = "build"
		}
		m.Preset = next
		return m, []Action{{Kind: "set-mode", Preset: next}}
	case "ctrl+r":
		m.ShowRules = !m.ShowRules
		return m, nil
	case "ctrl+j":
		m.ShowJobs = !m.ShowJobs
		return m, nil
	case "ctrl+z":
		if m.LastPreSnapSeq != nil {
			seq := *m.LastPreSnapSeq
			return m, []Action{{Kind: "undo", TargetSeq: seq, SnapshotID: m.LastPreSnapID}}
		}
		m.Notice = "no pre-step snapshot to undo"
		return m, nil
	case "ctrl+y":
		if m.StagedRevertSeq != nil {
			seq := *m.StagedRevertSeq
			return m, []Action{{Kind: "redo", TargetSeq: seq}}
		}
		m.Notice = "no staged revert to redo"
		return m, nil
	case "enter":
		text := strings.TrimSpace(m.Input)
		m.Input = ""
		if strings.HasPrefix(text, "/") {
			return handleCommand(m, text)
		}
		delivery := "steer"
		if m.QueueArmed {
			delivery = "queue"
			m.QueueArmed = false
		}
		if text == "" {
			return m, nil
		}
		return m, []Action{{Kind: "send-prompt", Text: text, Delivery: delivery}}
	case "backspace":
		runes := []rune(m.Input)
		if len(runes) > 0 {
			m.Input = string(runes[:len(runes)-1])
		}
		return m, nil
	default:
		if len([]rune(key)) == 1 {
			m.Input += key
		}
		return m, nil
	}
}

func extractBlocksText(obj map[string]any, field string) string {
	return extractBlocksByType(obj, field, "text", "text")
}

func extractBlocksByType(obj map[string]any, field, blockType, valueKey string) string {
	raw, ok := obj[field].([]any)
	if !ok {
		return ""
	}
	var out strings.Builder
	for _, item := range raw {
		block, ok := item.(map[string]any)
		if !ok {
			continue
		}
		if t, _ := block["type"].(string); t == blockType {
			if s, _ := block[valueKey].(string); s != "" {
				out.WriteString(s)
			}
		}
	}
	return out.String()
}

// View renders the current MVU state as plain/ANSI text.
func View(m Model) string {
	var b strings.Builder
	conn := "offline"
	if m.Connected {
		conn = "live"
	}
	runState := "idle"
	if m.TurnRunning {
		runState = "running"
	}
	modelLabel := m.ActiveModel
	if modelLabel == "" {
		modelLabel = "default"
	}
	fmt.Fprintf(&b, "[ruyi] session=%s model=%s mode=%s/%s turn=%d step=%d tokens=%d cache=%.0f%% cost=$%.4f status=%s(%s)\n",
		m.SessionID, modelLabel, m.Preset, m.ApprovalPolicy, m.Turn, m.Step, m.InputTokens, m.CacheHitRate*100, m.TotalCostUSD, conn, runState)
	b.WriteString(strings.Repeat("-", 72) + "\n")

	start := 0
	if len(m.Cards) > maxVisibleCards {
		start = len(m.Cards) - maxVisibleCards
		fmt.Fprintf(&b, "  ... (%d earlier cards hidden; use /clear to reset view)\n", start)
	}
	for _, c := range m.Cards[start:] {
		fmt.Fprintf(&b, "#%d [%s] %s\n", c.Seq, c.Title, c.Body)
	}

	if m.ShowHelp {
		b.WriteString("\n[Commands]\n")
		b.WriteString("  /mode build|plan        Switch preset (or toggle without arg)\n")
		b.WriteString("  /models                 Toggle available provider/model list\n")
		b.WriteString("  /model <provider/model> Switch session model route\n")
		b.WriteString("  /queue <text>           Queue prompt for next turn boundary\n")
		b.WriteString("  /sessions               Toggle session list\n")
		b.WriteString("  /switch <sessionId>     Attach to another session\n")
		b.WriteString("  /fork [childId]         Fork current session\n")
		b.WriteString("  /compact                Compact conversation context\n")
		b.WriteString("  /interrupt              Cancel pending admitted inputs\n")
		b.WriteString("  /jobs                   Toggle background jobs panel\n")
		b.WriteString("  /output <jobId>         Show job stdout/stderr slice\n")
		b.WriteString("  /input <jobId> <text>   Send line to interactive PTY job\n")
		b.WriteString("  /kill <jobId>           Kill a running job\n")
		b.WriteString("  /rules / /unrule <id>   Toggle or remove saved rules\n")
		b.WriteString("  /answer <text>          Answer pending question\n")
		b.WriteString("  /undo / /redo / /commit-revert   Manage snapshots/reverts\n")
		b.WriteString("  /clear / /help / /quit  View utilities\n")
	}

	if m.ShowModels {
		b.WriteString("\n[Models]\n")
		if len(m.Models) == 0 {
			b.WriteString("  (none)\n")
		}
		for _, md := range m.Models {
			marker := " "
			if md.ID == m.ActiveModel {
				marker = "*"
			}
			state := "no-key"
			if md.Configured {
				state = "ready"
			}
			fmt.Fprintf(&b, "  %s %s [%s]\n", marker, md.ID, state)
		}
	}

	if m.ShowSessions {
		b.WriteString("\n[Sessions]\n")
		if len(m.Sessions) == 0 {
			b.WriteString("  (none)\n")
		}
		for _, s := range m.Sessions {
			marker := " "
			if s.SessionID == m.SessionID {
				marker = "*"
			}
			fmt.Fprintf(&b, "  %s %s\n", marker, s.SessionID)
		}
	}

	if m.ShowRules {
		b.WriteString("\n[Saved Rules]\n")
		if len(m.SavedRules) == 0 {
			b.WriteString("  (none)\n")
		}
		for _, r := range m.SavedRules {
			if r.RuleID != "" {
				fmt.Fprintf(&b, "  - [%s] %s: %s\n", r.RuleID, r.Action, r.Resource)
			} else {
				fmt.Fprintf(&b, "  - %s: %s\n", r.Action, r.Resource)
			}
		}
	}

	if m.ShowJobs {
		b.WriteString("\n[Background Jobs]\n")
		if len(m.Jobs) == 0 {
			b.WriteString("  (none)\n")
		}
		for _, j := range m.Jobs {
			if j.ExitCode != nil {
				fmt.Fprintf(&b, "  - %s kind=%s status=%s exit=%d\n", j.JobID, j.Kind, j.Status, *j.ExitCode)
			} else {
				fmt.Fprintf(&b, "  - %s kind=%s status=%s\n", j.JobID, j.Kind, j.Status)
			}
		}
	}

	if m.ActiveJobOutput != nil {
		out := m.ActiveJobOutput
		fmt.Fprintf(&b, "\n[Job Output: %s (%d/%d bytes, status=%s)]\n", out.JobID, out.NextOffset, out.TotalBytes, out.Status)
		if out.Content == "" {
			b.WriteString("  (empty)\n")
		} else {
			b.WriteString(out.Content)
			if !strings.HasSuffix(out.Content, "\n") {
				b.WriteString("\n")
			}
		}
	}

	if len(m.PendingQuestions) > 0 {
		q := m.PendingQuestions[0]
		b.WriteString("\n[QUESTION PENDING]\n")
		fmt.Fprintf(&b, "  id=%s questions=%s\n", q.QuestionID, string(q.Questions))
		b.WriteString("  reply: /answer <text>\n")
	}

	if len(m.PendingApprovals) > 0 {
		a := m.PendingApprovals[0]
		b.WriteString("\n[APPROVAL REQUIRED]\n")
		fmt.Fprintf(&b, "  tool=%s action=%s resource=%s\n", a.ToolName, a.Action, a.Resource)
		if a.SuggestedRule != nil {
			fmt.Fprintf(&b, "  save pattern: %s %s\n", a.SuggestedRule.Action, a.SuggestedRule.Resource)
		}
		b.WriteString("  keys: [o] allow once  [a] allow always  [r] reject\n")
	}

	b.WriteString(strings.Repeat("-", 72) + "\n")
	delivery := "steer"
	if m.QueueArmed {
		delivery = "queue"
	}
	fmt.Fprintf(&b, "(%s) > %s\n", delivery, m.Input)
	b.WriteString("/help=commands  Enter=steer  /queue=queue  /mode=mode  /jobs=jobs  /sessions=sessions  /quit=quit\n")
	if m.Notice != "" {
		fmt.Fprintf(&b, "notice: %s\n", m.Notice)
	}
	return b.String()
}
