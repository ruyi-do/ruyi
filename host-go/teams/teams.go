package teams

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"sort"
	"strings"
	"sync"
	"time"

	"ruyi.local/host/eventstore"
)

// TeamSessionPrefix is the event-store stream prefix used for team state.
// These streams are internal coordination logs, not user chat sessions.
const TeamSessionPrefix = "team_"

const teamSessionPrefix = TeamSessionPrefix

var (
	validIDRe             = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$`)
	ErrTeamNotFound       = errors.New("TEAM_NOT_FOUND")
	ErrInvalidTeamID      = errors.New("INVALID_TEAM_ID")
	ErrNotTeamMember      = errors.New("NOT_TEAM_MEMBER")
	ErrTaskNotFound       = errors.New("TASK_NOT_FOUND")
	ErrTaskAlreadyClaimed = errors.New("TASK_ALREADY_CLAIMED")
	ErrTaskNotOwned       = errors.New("TASK_NOT_OWNED")
	ErrTaskInvalidState   = errors.New("TASK_INVALID_STATE")
)

type Team struct {
	TeamID         string `json:"teamId"`
	Name           string `json:"name"`
	Description    string `json:"description,omitempty"`
	OwnerSessionID string `json:"ownerSessionId"`
	CreatedAt      int64  `json:"createdAt"`
}

type Member struct {
	SessionID string `json:"sessionId"`
	Role      string `json:"role"`
	JoinedAt  int64  `json:"joinedAt"`
}

type Message struct {
	Seq           int    `json:"seq"`
	MessageID     string `json:"messageId"`
	TeamID        string `json:"teamId"`
	FromSessionID string `json:"fromSessionId"`
	ToSessionID   string `json:"toSessionId"` // session id or "*" for broadcast
	Body          string `json:"body"`
	CreatedAt     int64  `json:"createdAt"`
}

type Task struct {
	TaskID           string `json:"taskId"`
	TeamID           string `json:"teamId"`
	Title            string `json:"title"`
	Description      string `json:"description,omitempty"`
	Status           string `json:"status"` // open | claimed | completed | failed
	CreatorSessionID string `json:"creatorSessionId"`
	OwnerSessionID   string `json:"ownerSessionId,omitempty"`
	Summary          string `json:"summary,omitempty"`
	CreatedAt        int64  `json:"createdAt"`
	UpdatedAt        int64  `json:"updatedAt"`
}

type TeamState struct {
	Team     Team      `json:"team"`
	Members  []Member  `json:"members"`
	Messages []Message `json:"messages"`
	Tasks    []Task    `json:"tasks"`
}

// Manager coordinates multi-agent teams, cross-session messaging, and a shared
// task board using the existing append-only eventstore (no extra DB or schema).
type Manager struct {
	mu    sync.Mutex
	store *eventstore.Store
	now   func() int64
}

func NewManager(store *eventstore.Store) *Manager {
	return &Manager{
		store: store,
		now:   func() int64 { return time.Now().UnixMilli() },
	}
}

func teamStreamID(teamID string) string {
	return teamSessionPrefix + teamID
}

func newUniqueID(prefix string) (string, error) {
	var rnd [8]byte
	if _, err := rand.Read(rnd[:]); err != nil {
		return "", fmt.Errorf("generate %s id: %w", prefix, err)
	}
	return prefix + "_" + hex.EncodeToString(rnd[:]), nil
}

func (m *Manager) ensureStore() error {
	if m == nil || m.store == nil {
		return errors.New("event store not configured")
	}
	return nil
}

func (m *Manager) CreateTeam(teamID, name, description, ownerSessionID string) (TeamState, error) {
	if err := m.ensureStore(); err != nil {
		return TeamState{}, err
	}
	id := strings.TrimSpace(teamID)
	if id == "" {
		var err error
		id, err = newUniqueID("t")
		if err != nil {
			return TeamState{}, err
		}
	}
	if !validIDRe.MatchString(id) {
		return TeamState{}, ErrInvalidTeamID
	}
	name = strings.TrimSpace(name)
	if name == "" {
		return TeamState{}, errors.New("team name must not be empty")
	}
	owner := strings.TrimSpace(ownerSessionID)
	if owner == "" {
		return TeamState{}, errors.New("ownerSessionId must not be empty")
	}

	m.mu.Lock()
	defer m.mu.Unlock()
	streamID := teamStreamID(id)
	if _, exists, err := m.store.GetSession(streamID); err != nil {
		return TeamState{}, err
	} else if exists {
		return TeamState{}, fmt.Errorf("team %s already exists", id)
	}
	if _, err := m.store.OpenSession(streamID, []string{}, "team"); err != nil {
		return TeamState{}, err
	}
	ts := m.now()
	team := Team{
		TeamID:         id,
		Name:           name,
		Description:    strings.TrimSpace(description),
		OwnerSessionID: owner,
		CreatedAt:      ts,
	}
	member := Member{SessionID: owner, Role: "owner", JoinedAt: ts}
	if _, err := m.store.Append(streamID, []eventstore.EventInput{
		{Type: "team/created", Data: team, Time: ts},
		{Type: "team/member-added", Data: member, Time: ts},
	}); err != nil {
		return TeamState{}, err
	}
	return m.foldTeamLocked(id)
}

func (m *Manager) ListTeams() ([]Team, error) {
	if err := m.ensureStore(); err != nil {
		return nil, err
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	sessions, err := m.store.ListSessions(true)
	if err != nil {
		return nil, err
	}
	out := []Team{}
	for _, s := range sessions {
		if !strings.HasPrefix(s.SessionID, teamSessionPrefix) {
			continue
		}
		tid := strings.TrimPrefix(s.SessionID, teamSessionPrefix)
		st, err := m.foldTeamLocked(tid)
		if err != nil {
			continue
		}
		out = append(out, st.Team)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].CreatedAt < out[j].CreatedAt })
	return out, nil
}

func (m *Manager) GetTeam(teamID string) (TeamState, error) {
	if err := m.ensureStore(); err != nil {
		return TeamState{}, err
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.foldTeamLocked(strings.TrimSpace(teamID))
}

func (m *Manager) AddMember(teamID, sessionID, role string) (Member, error) {
	if err := m.ensureStore(); err != nil {
		return Member{}, err
	}
	tid := strings.TrimSpace(teamID)
	sid := strings.TrimSpace(sessionID)
	if sid == "" {
		return Member{}, errors.New("sessionId must not be empty")
	}
	role = strings.TrimSpace(role)
	if role == "" {
		role = "member"
	}

	m.mu.Lock()
	defer m.mu.Unlock()
	if _, err := m.foldTeamLocked(tid); err != nil {
		return Member{}, err
	}
	member := Member{SessionID: sid, Role: role, JoinedAt: m.now()}
	if _, err := m.store.Append(teamStreamID(tid), []eventstore.EventInput{
		{Type: "team/member-added", Data: member, Time: member.JoinedAt},
	}); err != nil {
		return Member{}, err
	}
	return member, nil
}

func (m *Manager) SendMessage(teamID, fromSessionID, toSessionID, body string) (Message, error) {
	if err := m.ensureStore(); err != nil {
		return Message{}, err
	}
	tid := strings.TrimSpace(teamID)
	from := strings.TrimSpace(fromSessionID)
	to := strings.TrimSpace(toSessionID)
	text := strings.TrimSpace(body)
	if text == "" {
		return Message{}, errors.New("message body must not be empty")
	}
	if to == "" {
		to = "*"
	}

	m.mu.Lock()
	defer m.mu.Unlock()
	st, err := m.foldTeamLocked(tid)
	if err != nil {
		return Message{}, err
	}
	members := map[string]bool{}
	for _, mem := range st.Members {
		members[mem.SessionID] = true
	}
	if !members[from] {
		return Message{}, fmt.Errorf("%w: sender %s", ErrNotTeamMember, from)
	}
	if to != "*" && !members[to] {
		return Message{}, fmt.Errorf("%w: recipient %s", ErrNotTeamMember, to)
	}
	ts := m.now()
	msgID, err := newUniqueID("msg")
	if err != nil {
		return Message{}, err
	}
	msg := Message{
		MessageID:     msgID,
		TeamID:        tid,
		FromSessionID: from,
		ToSessionID:   to,
		Body:          text,
		CreatedAt:     ts,
	}
	evs, err := m.store.Append(teamStreamID(tid), []eventstore.EventInput{
		{Type: "team/message", Data: msg, Time: ts},
	})
	if err != nil {
		return Message{}, err
	}
	if len(evs) > 0 {
		msg.Seq = evs[0].Seq
	}
	// Fan out audit event into recipient session logs if they exist.
	targets := []string{}
	if to == "*" {
		for _, mem := range st.Members {
			if mem.SessionID != from {
				targets = append(targets, mem.SessionID)
			}
		}
	} else {
		targets = append(targets, to)
	}
	for _, target := range targets {
		if _, exists, _ := m.store.GetSession(target); exists {
			_, _ = m.store.Append(target, []eventstore.EventInput{
				{Type: "team/message-received", Data: msg, Time: ts},
			})
		}
	}
	return msg, nil
}

func (m *Manager) ListMessages(teamID, recipientSessionID string, afterSeq int) ([]Message, error) {
	st, err := m.GetTeam(teamID)
	if err != nil {
		return nil, err
	}
	filter := strings.TrimSpace(recipientSessionID)
	out := make([]Message, 0, len(st.Messages))
	for _, msg := range st.Messages {
		if msg.Seq <= afterSeq {
			continue
		}
		if filter != "" && msg.ToSessionID != "*" && msg.ToSessionID != filter && msg.FromSessionID != filter {
			continue
		}
		out = append(out, msg)
	}
	return out, nil
}

func (m *Manager) CreateTask(teamID, creatorSessionID, title, description string) (Task, error) {
	if err := m.ensureStore(); err != nil {
		return Task{}, err
	}
	tid := strings.TrimSpace(teamID)
	creator := strings.TrimSpace(creatorSessionID)
	title = strings.TrimSpace(title)
	if title == "" {
		return Task{}, errors.New("task title must not be empty")
	}

	m.mu.Lock()
	defer m.mu.Unlock()
	st, err := m.foldTeamLocked(tid)
	if err != nil {
		return Task{}, err
	}
	if !hasMember(st.Members, creator) {
		return Task{}, fmt.Errorf("%w: creator %s", ErrNotTeamMember, creator)
	}
	ts := m.now()
	taskID, err := newUniqueID("task")
	if err != nil {
		return Task{}, err
	}
	task := Task{
		TaskID:           taskID,
		TeamID:           tid,
		Title:            title,
		Description:      strings.TrimSpace(description),
		Status:           "open",
		CreatorSessionID: creator,
		CreatedAt:        ts,
		UpdatedAt:        ts,
	}
	if _, err := m.store.Append(teamStreamID(tid), []eventstore.EventInput{
		{Type: "team/task-created", Data: task, Time: ts},
	}); err != nil {
		return Task{}, err
	}
	return task, nil
}

func (m *Manager) ClaimTask(teamID, taskID, sessionID string) (Task, error) {
	if err := m.ensureStore(); err != nil {
		return Task{}, err
	}
	tid := strings.TrimSpace(teamID)
	sid := strings.TrimSpace(sessionID)

	m.mu.Lock()
	defer m.mu.Unlock()
	st, err := m.foldTeamLocked(tid)
	if err != nil {
		return Task{}, err
	}
	if !hasMember(st.Members, sid) {
		return Task{}, fmt.Errorf("%w: %s", ErrNotTeamMember, sid)
	}
	task, ok := findTask(st.Tasks, taskID)
	if !ok {
		return Task{}, ErrTaskNotFound
	}
	if task.Status != "open" {
		return Task{}, fmt.Errorf("%w: task is %s (owner=%s)", ErrTaskAlreadyClaimed, task.Status, task.OwnerSessionID)
	}
	ts := m.now()
	task.Status = "claimed"
	task.OwnerSessionID = sid
	task.UpdatedAt = ts
	if _, err := m.store.Append(teamStreamID(tid), []eventstore.EventInput{
		{Type: "team/task-updated", Data: task, Time: ts},
	}); err != nil {
		return Task{}, err
	}
	return task, nil
}

func (m *Manager) FinishTask(teamID, taskID, sessionID, status, summary string) (Task, error) {
	if err := m.ensureStore(); err != nil {
		return Task{}, err
	}
	if status != "completed" && status != "failed" {
		return Task{}, ErrTaskInvalidState
	}
	tid := strings.TrimSpace(teamID)
	sid := strings.TrimSpace(sessionID)

	m.mu.Lock()
	defer m.mu.Unlock()
	st, err := m.foldTeamLocked(tid)
	if err != nil {
		return Task{}, err
	}
	task, ok := findTask(st.Tasks, taskID)
	if !ok {
		return Task{}, ErrTaskNotFound
	}
	if task.Status != "claimed" {
		return Task{}, fmt.Errorf("%w: task must be claimed before marking %s", ErrTaskInvalidState, status)
	}
	if task.OwnerSessionID != sid {
		return Task{}, fmt.Errorf("%w: owned by %s", ErrTaskNotOwned, task.OwnerSessionID)
	}
	ts := m.now()
	task.Status = status
	task.Summary = strings.TrimSpace(summary)
	task.UpdatedAt = ts
	if _, err := m.store.Append(teamStreamID(tid), []eventstore.EventInput{
		{Type: "team/task-updated", Data: task, Time: ts},
	}); err != nil {
		return Task{}, err
	}
	return task, nil
}

func (m *Manager) foldTeamLocked(teamID string) (TeamState, error) {
	if !validIDRe.MatchString(teamID) {
		return TeamState{}, ErrInvalidTeamID
	}
	streamID := teamStreamID(teamID)
	if _, exists, err := m.store.GetSession(streamID); err != nil {
		return TeamState{}, err
	} else if !exists {
		return TeamState{}, ErrTeamNotFound
	}
	events, err := m.store.ReadAfter(streamID, -1)
	if err != nil {
		return TeamState{}, err
	}
	state := TeamState{
		Members:  []Member{},
		Messages: []Message{},
		Tasks:    []Task{},
	}
	memberIdx := map[string]int{}
	taskIdx := map[string]int{}
	for _, ev := range events {
		switch ev.Type {
		case "team/created":
			var t Team
			if json.Unmarshal(ev.Data, &t) == nil {
				state.Team = t
			}
		case "team/member-added":
			var mem Member
			if json.Unmarshal(ev.Data, &mem) == nil && mem.SessionID != "" {
				if idx, ok := memberIdx[mem.SessionID]; ok {
					state.Members[idx] = mem
				} else {
					memberIdx[mem.SessionID] = len(state.Members)
					state.Members = append(state.Members, mem)
				}
			}
		case "team/message":
			var msg Message
			if json.Unmarshal(ev.Data, &msg) == nil {
				msg.Seq = ev.Seq
				state.Messages = append(state.Messages, msg)
			}
		case "team/task-created", "team/task-updated":
			var task Task
			if json.Unmarshal(ev.Data, &task) == nil && task.TaskID != "" {
				if idx, ok := taskIdx[task.TaskID]; ok {
					state.Tasks[idx] = task
				} else {
					taskIdx[task.TaskID] = len(state.Tasks)
					state.Tasks = append(state.Tasks, task)
				}
			}
		}
	}
	return state, nil
}

func hasMember(members []Member, sessionID string) bool {
	for _, m := range members {
		if m.SessionID == sessionID {
			return true
		}
	}
	return false
}

func findTask(tasks []Task, taskID string) (Task, bool) {
	for _, t := range tasks {
		if t.TaskID == taskID {
			return t, true
		}
	}
	return Task{}, false
}
