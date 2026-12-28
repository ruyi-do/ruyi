package main

import (
	"encoding/json"
	"fmt"
	"strings"
)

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
type PolicyMsg struct{ Policy PolicyView }
type MetricsMsg struct{ Metrics MetricsSummary }
type ConnectedMsg struct{ Connected bool }
type KeyMsg struct{ Key string }

// Action is a side effect requested by Update for the runtime loop to execute.
type Action struct {
	Kind       string // send-prompt | set-mode | approve | answer | kill-job | undo | redo | quit
	Text       string
	Delivery   string
	Preset     string
	ApprovalID string
	QuestionID string
	JobID      string
	Decision   string // allow | deny | cancel
	SavedRule  *SavedRule
	TargetSeq  int
}

// Model holds pure view state for the TUI (no durable session store, §8.1).
type Model struct {
	SessionID        string
	Connected        bool
	LastSeq          int
	Preset           string // build | plan
	ApprovalPolicy   string // ask | never
	Turn             int
	Step             int
	InputTokens      int
	CacheHitRate     float64
	Cards            []Card
	SavedRules       []SavedRule
	PendingApprovals []PendingApproval
	PendingQuestions []PendingQuestion
	Jobs             []JobRecord
	Input            string
	QueueArmed       bool // Ctrl+X pressed before Enter => queue delivery
	ShowRules        bool
	ShowJobs         bool
	StagedRevertSeq  *int
	LastPreSnapSeq   *int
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
		m.SavedRules = v.Policy.SavedRules
		return m, nil

	case MetricsMsg:
		m.Turn = v.Metrics.Quality.Turns
		m.Step = v.Metrics.Quality.Steps
		m.InputTokens = v.Metrics.Cache.InputTokens
		m.CacheHitRate = v.Metrics.Cache.HitRate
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

	case EventMsg:
		ev := v.Event
		if ev.Seq <= m.LastSeq {
			return m, nil
		}
		m.LastSeq = ev.Seq
		m = applyEvent(m, ev)
		return m, nil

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
		if t, ok := data["turn"].(float64); ok {
			m.Turn = int(t)
		}
		m.Cards = append(m.Cards, Card{Seq: ev.Seq, Kind: "system", Title: "turn/start", Body: fmt.Sprintf("turn %d", m.Turn)})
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
		if key, _ := data["key"].(string); key == "preset" {
			if val, _ := data["value"].(string); val != "" {
				m.Preset = val
			}
		}
	case "snapshot/created":
		if phase, _ := data["phase"].(string); phase == "pre" {
			seq := ev.Seq
			m.LastPreSnapSeq = &seq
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
	case "job/exited":
		m.Cards = append(m.Cards, Card{Seq: ev.Seq, Kind: "system", Title: "job/exited", Body: string(ev.Data)})
	}
	return m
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
			return m, []Action{{Kind: "undo", TargetSeq: seq}}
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
		if strings.HasPrefix(text, "/answer ") && len(m.PendingQuestions) > 0 {
			ans := strings.TrimSpace(strings.TrimPrefix(text, "/answer "))
			q := m.PendingQuestions[0]
			m.PendingQuestions = m.PendingQuestions[1:]
			return m, []Action{{Kind: "answer", QuestionID: q.QuestionID, Text: ans}}
		}
		if strings.HasPrefix(text, "/kill ") {
			jid := strings.TrimSpace(strings.TrimPrefix(text, "/kill "))
			if jid != "" {
				return m, []Action{{Kind: "kill-job", JobID: jid}}
			}
			return m, nil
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
	fmt.Fprintf(&b, "[ruyi] session=%s mode=%s turn=%d step=%d tokens=%d cache=%.0f%% status=%s\n",
		m.SessionID, m.Preset, m.Turn, m.Step, m.InputTokens, m.CacheHitRate*100, conn)
	b.WriteString(strings.Repeat("-", 72) + "\n")

	for _, c := range m.Cards {
		fmt.Fprintf(&b, "#%d [%s] %s\n", c.Seq, c.Title, c.Body)
	}

	if m.ShowRules {
		b.WriteString("\n[Saved Rules]\n")
		if len(m.SavedRules) == 0 {
			b.WriteString("  (none)\n")
		}
		for _, r := range m.SavedRules {
			fmt.Fprintf(&b, "  - %s: %s\n", r.Action, r.Resource)
		}
	}

	if m.ShowJobs {
		b.WriteString("\n[Background Jobs]\n")
		if len(m.Jobs) == 0 {
			b.WriteString("  (none)\n")
		}
		for _, j := range m.Jobs {
			fmt.Fprintf(&b, "  - %s kind=%s status=%s\n", j.JobID, j.Kind, j.Status)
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
	b.WriteString("Enter=steer  Ctrl+X Enter=queue  Ctrl+P=mode  Ctrl+Z=undo  Ctrl+Y=redo  Ctrl+R=rules  Ctrl+J=jobs  Ctrl+C=quit\n")
	if m.Notice != "" {
		fmt.Fprintf(&b, "notice: %s\n", m.Notice)
	}
	return b.String()
}
