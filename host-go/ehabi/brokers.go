package ehabi

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"time"

	"ruyi.local/host/capability"
	"ruyi.local/host/eventstore"
)

type SavedRule struct {
	Action   string `json:"action"`
	Resource string `json:"resource"`
}

type PendingApprovalInfo struct {
	ApprovalID    string     `json:"approvalId"`
	CallID        string     `json:"callId,omitempty"`
	ToolName      string     `json:"toolName"`
	Action        string     `json:"action"`
	Resource      string     `json:"resource"`
	Reason        string     `json:"reason,omitempty"`
	SuggestedRule *SavedRule `json:"suggestedRule,omitempty"`
	CreatedAt     int64      `json:"createdAt"`
}

type ApprovalResult struct {
	ApprovalID   string     `json:"approvalId"`
	Outcome      string     `json:"outcome"`
	SavedRule    *SavedRule `json:"savedRule,omitempty"`
	PolicyDigest string     `json:"policyDigest,omitempty"`
}

type pendingApproval struct {
	info PendingApprovalInfo
	ch   chan ApprovalResult
}

type PendingQuestionInfo struct {
	QuestionID string          `json:"questionId"`
	Questions  json.RawMessage `json:"questions"`
	CreatedAt  int64           `json:"createdAt"`
}

type QuestionResult struct {
	QuestionID string `json:"questionId"`
	Answered   bool   `json:"answered"`
	Answer     any    `json:"answer,omitempty"`
	Reason     string `json:"reason,omitempty"`
}

type pendingQuestion struct {
	info PendingQuestionInfo
	ch   chan QuestionResult
}

var (
	ErrApprovalNotFound = errors.New("APPROVAL_NOT_FOUND")
	ErrApprovalResolved = errors.New("APPROVAL_ALREADY_RESOLVED")
	ErrQuestionNotFound = errors.New("QUESTION_NOT_FOUND")
	ErrQuestionAnswered = errors.New("QUESTION_ALREADY_ANSWERED")
	ErrInvalidRule      = errors.New("INVALID_SAVED_RULE")
	ErrInvalidDecision  = errors.New("INVALID_DECISION")
)

func randomBrokerID(prefix string) string {
	var b [8]byte
	_, _ = rand.Read(b[:])
	return prefix + "_" + hex.EncodeToString(b[:])
}

var shellForbiddenRe = regexp.MustCompile(`[;&|<>` + "`" + `$()\n\r\x00\\]`)

func isWithinRoot(root, candidate string) bool {
	if candidate == root {
		return true
	}
	if strings.HasSuffix(root, string(filepath.Separator)) {
		return strings.HasPrefix(candidate, root)
	}
	return strings.HasPrefix(candidate, root+string(filepath.Separator))
}

// validateSavedRule enforces §5.4 / §12.4 parity with host/src/ehabi/saved-rules.ts.
func validateSavedRule(rule SavedRule, requestedAction string, suggested *SavedRule, roots []string) error {
	action := rule.Action
	resource := rule.Resource
	if action == "" || resource == "" {
		return fmt.Errorf("%w: savedRule action and resource must be non-empty", ErrInvalidRule)
	}
	if action != requestedAction {
		return fmt.Errorf("%w: savedRule action must match the requested action", ErrInvalidRule)
	}
	if suggested == nil {
		return fmt.Errorf("%w: this request has no suggested saved pattern", ErrInvalidRule)
	}
	if action != suggested.Action || resource != suggested.Resource {
		return fmt.Errorf("%w: savedRule must match suggestedRule pattern", ErrInvalidRule)
	}
	if action == "shell" {
		if resource == "*" || !strings.HasSuffix(resource, " *") {
			return fmt.Errorf("%w: shell savedRule must be a command prefix ending with \" *\"", ErrInvalidRule)
		}
		prefix := strings.TrimSuffix(resource, " *")
		if strings.TrimSpace(prefix) == "" || strings.Contains(prefix, "*") || shellForbiddenRe.MatchString(prefix) {
			return fmt.Errorf("%w: shell savedRule prefix contains forbidden characters or is empty", ErrInvalidRule)
		}
		return nil
	}
	if action == "edit" || action == "write" || action == "patch" {
		if resource == "*" || resource == "**" {
			return fmt.Errorf("%w: edit savedRule cannot be a bare wildcard", ErrInvalidRule)
		}
		for _, seg := range strings.FieldsFunc(resource, func(r rune) bool { return r == '/' || r == '\\' }) {
			if seg == ".." {
				return fmt.Errorf("%w: savedRule cannot contain .. segments", ErrInvalidRule)
			}
		}
		if !filepath.IsAbs(resource) {
			return fmt.Errorf("%w: edit savedRule must be an absolute workspace path", ErrInvalidRule)
		}
		concrete := resource
		if idx := strings.IndexAny(resource, "*?"); idx >= 0 {
			concrete = resource[:idx]
		}
		base := concrete
		if !strings.HasSuffix(concrete, "/") {
			base = filepath.Dir(concrete)
		}
		baseResolved := filepath.Clean(base)
		inRoot := false
		for _, root := range roots {
			if isWithinRoot(root, baseResolved) {
				inRoot = true
				break
			}
		}
		if !inRoot {
			return fmt.Errorf("%w: edit savedRule must stay inside a workspace root", ErrInvalidRule)
		}
		stripped := strings.ReplaceAll(strings.ReplaceAll(concrete, "*", ""), "/", "")
		if baseResolved == "/" || stripped == "" {
			return fmt.Errorf("%w: edit savedRule needs a concrete in-workspace path", ErrInvalidRule)
		}
		return nil
	}
	if action == "webfetch" {
		if err := validateWebFetchSavedRule(resource); err != nil {
			return fmt.Errorf("%w: %v", ErrInvalidRule, err)
		}
		return nil
	}
	if action == "websearch" {
		if resource != "websearch" {
			return fmt.Errorf("%w: websearch savedRule must be websearch", ErrInvalidRule)
		}
		return nil
	}
	if action == "memory" {
		if resource != memoryCapResource {
			return fmt.Errorf("%w: memory savedRule must be %s", ErrInvalidRule, memoryCapResource)
		}
		return nil
	}
	if resource == "*" || resource == "**" {
		return fmt.Errorf("%w: bare wildcard savedRule rejected", ErrInvalidRule)
	}
	return nil
}

func (s *Server) ListPendingApprovals() []PendingApprovalInfo {
	s.mu.Lock()
	defer s.mu.Unlock()
	out := make([]PendingApprovalInfo, 0, len(s.pendingApprovals))
	for _, e := range s.pendingApprovals {
		out = append(out, e.info)
	}
	sort.Slice(out, func(i, k int) bool {
		if out[i].CreatedAt != out[k].CreatedAt {
			return out[i].CreatedAt < out[k].CreatedAt
		}
		return out[i].ApprovalID < out[k].ApprovalID
	})
	return out
}

func (s *Server) ListPendingQuestions() []PendingQuestionInfo {
	s.mu.Lock()
	defer s.mu.Unlock()
	out := make([]PendingQuestionInfo, 0, len(s.pendingQuestions))
	for _, e := range s.pendingQuestions {
		out = append(out, e.info)
	}
	sort.Slice(out, func(i, k int) bool {
		if out[i].CreatedAt != out[k].CreatedAt {
			return out[i].CreatedAt < out[k].CreatedAt
		}
		return out[i].QuestionID < out[k].QuestionID
	})
	return out
}

func (s *Server) Close() {
	s.mu.Lock()
	sid := s.sessionID
	approvals := make([]*pendingApproval, 0, len(s.pendingApprovals))
	for id, e := range s.pendingApprovals {
		approvals = append(approvals, e)
		delete(s.pendingApprovals, id)
		s.resolvedApprovals[id] = true
	}
	questions := make([]*pendingQuestion, 0, len(s.pendingQuestions))
	for id, e := range s.pendingQuestions {
		questions = append(questions, e)
		delete(s.pendingQuestions, id)
		s.resolvedQuestions[id] = true
	}
	cancels := make([]context.CancelFunc, 0, len(s.activeCtx))
	for id, c := range s.activeCtx {
		cancels = append(cancels, c)
		delete(s.activeCtx, id)
	}
	shellHome := s.shellHome
	s.shellHome = ""
	s.mu.Unlock()

	for _, c := range cancels {
		c()
	}
	if s.jobs != nil && sid != "" {
		s.jobs.KillSession(sid)
	}
	if shellHome != "" {
		_ = os.RemoveAll(shellHome)
	}
	for _, a := range approvals {
		if s.store != nil && sid != "" {
			_, _ = s.store.Append(sid, []eventstore.EventInput{
				{Type: "approval/decided", Data: map[string]any{"approvalId": a.info.ApprovalID, "outcome": "cancelled"}},
			})
		}
		a.ch <- ApprovalResult{ApprovalID: a.info.ApprovalID, Outcome: "cancelled"}
	}
	for _, q := range questions {
		if s.store != nil && sid != "" {
			_, _ = s.store.Append(sid, []eventstore.EventInput{
				{Type: "question/answered", Data: map[string]any{"questionId": q.info.QuestionID, "answered": false, "reason": "cancelled"}},
			})
		}
		q.ch <- QuestionResult{QuestionID: q.info.QuestionID, Answered: false, Reason: "cancelled"}
	}
}

func (s *Server) RespondApproval(approvalID, decision string, savedRule *SavedRule) (ApprovalResult, error) {
	if decision != "allow" && decision != "deny" && decision != "cancel" {
		return ApprovalResult{}, fmt.Errorf("%w: decision must be allow, deny, or cancel", ErrInvalidDecision)
	}
	var appliedRule *SavedRule
	outcome := "rejected"
	if decision == "allow" {
		outcome = "allowed-once"
	} else if decision == "cancel" {
		outcome = "cancelled"
	}

	// Check preset before taking s.mu because foldedPolicy acquires s.mu itself.
	wasPlanPreset := false
	if decision == "allow" && s.store != nil && s.sessionID != "" {
		_, preset, _, _ := s.foldedPolicy(s.sessionID)
		wasPlanPreset = preset == "plan"
	}

	// Hold s.mu through claim+audit append so exactly one responder can resolve an entry
	// and the approval/decided pair is never written twice or lost.
	s.mu.Lock()
	entry, ok := s.pendingApprovals[approvalID]
	if !ok {
		resolved := s.resolvedApprovals[approvalID]
		s.mu.Unlock()
		if resolved {
			return ApprovalResult{}, ErrApprovalResolved
		}
		return ApprovalResult{}, ErrApprovalNotFound
	}
	if savedRule != nil {
		if decision != "allow" {
			s.mu.Unlock()
			return ApprovalResult{}, fmt.Errorf("%w: savedRule requires decision allow", ErrInvalidRule)
		}
		if err := validateSavedRule(*savedRule, entry.info.Action, entry.info.SuggestedRule, s.roots); err != nil {
			s.mu.Unlock()
			return ApprovalResult{}, err
		}
		cp := *savedRule
		appliedRule = &cp
	}
	sid := s.sessionID
	decidedData := map[string]any{"approvalId": approvalID, "outcome": outcome}
	if appliedRule != nil {
		decidedData["savedRule"] = appliedRule
	}
	events := []eventstore.EventInput{{Type: "approval/decided", Data: decidedData}}
	if decision == "allow" && entry.info.ToolName == "exit_plan" && wasPlanPreset {
		// ExitPlanMode primitive: approving exit_plan commits the host-owned preset
		// transition in the same atomic batch as approval/decided so policyDigest and
		// subsequent kernel capability tokens immediately observe preset=build.
		events = append(events, eventstore.EventInput{
			Type: "policy/set", Data: map[string]string{"key": "preset", "value": "build"},
		})
	}
	if appliedRule != nil {
		events = append(events, eventstore.EventInput{
			Type: "permission/rule-added",
			Data: map[string]any{
				"ruleId":           randomBrokerID("rule"),
				"action":           appliedRule.Action,
				"resource":         appliedRule.Resource,
				"sourceApprovalId": approvalID,
				"scope":            "project",
				"createdAt":        time.Now().UnixMilli(),
			},
		})
	}
	if s.store != nil && sid != "" {
		if _, err := s.store.Append(sid, events); err != nil {
			s.mu.Unlock()
			return ApprovalResult{}, err
		}
	}
	delete(s.pendingApprovals, approvalID)
	s.resolvedApprovals[approvalID] = true
	s.mu.Unlock()

	digest, _, _, _ := s.foldedPolicy(sid)
	res := ApprovalResult{
		ApprovalID:   approvalID,
		Outcome:      outcome,
		SavedRule:    appliedRule,
		PolicyDigest: digest,
	}
	entry.ch <- res
	return res, nil
}

func (s *Server) AnswerQuestion(questionID string, answer any) (QuestionResult, error) {
	if _, err := json.Marshal(answer); err != nil {
		return QuestionResult{}, err
	}
	s.mu.Lock()
	entry, ok := s.pendingQuestions[questionID]
	if !ok {
		resolved := s.resolvedQuestions[questionID]
		s.mu.Unlock()
		if resolved {
			return QuestionResult{}, ErrQuestionAnswered
		}
		return QuestionResult{}, ErrQuestionNotFound
	}
	sid := s.sessionID
	if s.store != nil && sid != "" {
		if _, err := s.store.Append(sid, []eventstore.EventInput{
			{Type: "question/answered", Data: map[string]any{"questionId": questionID, "answer": answer}},
		}); err != nil {
			s.mu.Unlock()
			return QuestionResult{}, err
		}
	}
	delete(s.pendingQuestions, questionID)
	s.resolvedQuestions[questionID] = true
	s.mu.Unlock()

	res := QuestionResult{QuestionID: questionID, Answered: true, Answer: answer}
	entry.ch <- res
	return res, nil
}

func (s *Server) handlePermissionAsk(ctx context.Context, id, rawParams json.RawMessage, sessionID string) *rpcResponse {
	if s.store == nil {
		return errResp(id, -32603, "event store unavailable", map[string]string{"code": "EVENT_STORE_UNAVAILABLE"})
	}
	var p struct {
		CallID        string     `json:"callId"`
		EffectID      string     `json:"effectId"`
		ToolName      string     `json:"toolName"`
		Action        string     `json:"action"`
		Resource      string     `json:"resource"`
		Reason        string     `json:"reason"`
		SuggestedRule *SavedRule `json:"suggestedRule"`
	}
	if err := json.Unmarshal(rawParams, &p); err != nil || p.ToolName == "" || p.Action == "" || p.Resource == "" {
		return errResp(id, -32602, "permission.ask requires toolName, action, and resource", nil)
	}
	callCtx, cleanup := s.trackActive(ctx, id, p.EffectID)
	defer cleanup()
	approvalID := randomBrokerID("apr")
	now := time.Now().UnixMilli()
	digest, _, approvalPolicy, rules := s.foldedPolicy(sessionID)
	key := effectFixtureKey("permission.ask", rawParams)
	if s.mode == ModeReplay {
		if rec, ok := s.fixtures.GetEffect(key); ok {
			if p.ToolName == "exit_plan" {
				if rawRec, err := json.Marshal(rec); err == nil {
					var parsed ApprovalResult
					if err := json.Unmarshal(rawRec, &parsed); err == nil && parsed.Outcome == "allowed-once" {
						_, curPreset, _, _ := s.foldedPolicy(sessionID)
						if curPreset == "plan" {
							if _, err := s.store.Append(sessionID, []eventstore.EventInput{{Type: "policy/set", Data: map[string]string{"key": "preset", "value": "build"}}}); err == nil {
								parsedDigest, _, _, _ := s.foldedPolicy(sessionID)
								parsed.PolicyDigest = parsedDigest
							}
						}
						return okResp(id, parsed)
					}
				}
			}
			return okResp(id, rec)
		}
		return okResp(id, ApprovalResult{ApprovalID: approvalID, Outcome: "unavailable", PolicyDigest: digest})
	}
	if s.mode == ModeDryRun {
		sim := simulatedPolicyDecision(p.Action, p.Resource, rules, approvalPolicy)
		outcome := "allowed-once"
		if sim == "would_deny" {
			outcome = "rejected"
		}
		evInputs := []eventstore.EventInput{
			{Type: "approval/asked", Data: map[string]any{"approvalId": approvalID, "toolName": p.ToolName, "action": p.Action, "resource": p.Resource, "mode": ModeDryRun, "decision": sim}, Time: now},
			{Type: "approval/decided", Data: map[string]any{"approvalId": approvalID, "outcome": outcome, "mode": ModeDryRun}},
		}
		if p.ToolName == "exit_plan" && outcome == "allowed-once" {
			evInputs = append(evInputs, eventstore.EventInput{Type: "policy/set", Data: map[string]string{"key": "preset", "value": "build"}})
		}
		_, _ = s.store.Append(sessionID, evInputs)
		digest, _, _, _ = s.foldedPolicy(sessionID)
		res := ApprovalResult{ApprovalID: approvalID, Outcome: outcome, PolicyDigest: digest}
		s.fixtures.RecordEffect(key, res)
		return okResp(id, res)
	}

	askedData := map[string]any{
		"approvalId": approvalID,
		"toolName":   p.ToolName,
		"action":     p.Action,
		"resource":   p.Resource,
	}
	if p.CallID != "" {
		askedData["callId"] = p.CallID
	}
	if p.Reason != "" {
		askedData["reason"] = p.Reason
	}
	if p.SuggestedRule != nil {
		askedData["suggestedRule"] = p.SuggestedRule
	}
	if _, err := s.store.Append(sessionID, []eventstore.EventInput{{Type: "approval/asked", Data: askedData, Time: now}}); err != nil {
		return errResp(id, -32603, err.Error(), nil)
	}

	// Deterministic fail-closed rejection when approvalPolicy == "never".
	if approvalPolicy == "never" {
		_, _ = s.store.Append(sessionID, []eventstore.EventInput{
			{Type: "approval/decided", Data: map[string]any{"approvalId": approvalID, "outcome": "rejected"}},
		})
		digest, _, _, _ := s.foldedPolicy(sessionID)
		return okResp(id, ApprovalResult{ApprovalID: approvalID, Outcome: "rejected", PolicyDigest: digest})
	}

	entry := &pendingApproval{
		info: PendingApprovalInfo{
			ApprovalID:    approvalID,
			CallID:        p.CallID,
			ToolName:      p.ToolName,
			Action:        p.Action,
			Resource:      p.Resource,
			Reason:        p.Reason,
			SuggestedRule: p.SuggestedRule,
			CreatedAt:     now,
		},
		ch: make(chan ApprovalResult, 1),
	}
	s.mu.Lock()
	s.pendingApprovals[approvalID] = entry
	s.mu.Unlock()

	select {
	case res := <-entry.ch:
		s.fixtures.RecordEffect(key, res)
		return okResp(id, res)
	case <-callCtx.Done():
		s.mu.Lock()
		if _, stillPending := s.pendingApprovals[approvalID]; stillPending {
			delete(s.pendingApprovals, approvalID)
			s.resolvedApprovals[approvalID] = true
			s.mu.Unlock()
			_, _ = s.store.Append(sessionID, []eventstore.EventInput{
				{Type: "approval/decided", Data: map[string]any{"approvalId": approvalID, "outcome": "cancelled"}},
			})
			return okResp(id, ApprovalResult{ApprovalID: approvalID, Outcome: "cancelled"})
		}
		s.mu.Unlock()
		res := <-entry.ch
		s.fixtures.RecordEffect(key, res)
		return okResp(id, res)
	}
}

func (s *Server) handleQuestionAsk(ctx context.Context, id, rawParams json.RawMessage, sessionID string) *rpcResponse {
	if s.store == nil {
		return errResp(id, -32603, "event store unavailable", map[string]string{"code": "EVENT_STORE_UNAVAILABLE"})
	}
	var p struct {
		EffectID  string          `json:"effectId"`
		Questions json.RawMessage `json:"questions"`
	}
	if err := json.Unmarshal(rawParams, &p); err != nil || len(p.Questions) == 0 {
		return errResp(id, -32602, "question.ask requires questions", nil)
	}
	key := effectFixtureKey("question.ask", rawParams)
	questionID := randomBrokerID("q")
	now := time.Now().UnixMilli()
	if s.mode == ModeReplay {
		if rec, ok := s.fixtures.GetEffect(key); ok {
			return okResp(id, rec)
		}
		return okResp(id, QuestionResult{QuestionID: questionID, Answered: false, Reason: "REPLAY_MISMATCH"})
	}
	if s.mode == ModeDryRun {
		res := QuestionResult{QuestionID: questionID, Answered: false, Reason: "simulated"}
		_, _ = s.store.Append(sessionID, []eventstore.EventInput{
			{Type: "question/asked", Data: map[string]any{"questionId": questionID, "questions": p.Questions, "mode": ModeDryRun}, Time: now},
			{Type: "question/answered", Data: map[string]any{"questionId": questionID, "answered": false, "reason": "simulated", "mode": ModeDryRun}},
		})
		s.fixtures.RecordEffect(key, res)
		return okResp(id, res)
	}
	callCtx, cleanup := s.trackActive(ctx, id, p.EffectID)
	defer cleanup()
	if _, err := s.store.Append(sessionID, []eventstore.EventInput{
		{Type: "question/asked", Data: map[string]any{"questionId": questionID, "questions": p.Questions}, Time: now},
	}); err != nil {
		return errResp(id, -32603, err.Error(), nil)
	}
	entry := &pendingQuestion{
		info: PendingQuestionInfo{
			QuestionID: questionID,
			Questions:  append(json.RawMessage(nil), p.Questions...),
			CreatedAt:  now,
		},
		ch: make(chan QuestionResult, 1),
	}
	s.mu.Lock()
	s.pendingQuestions[questionID] = entry
	s.mu.Unlock()

	select {
	case res := <-entry.ch:
		s.fixtures.RecordEffect(key, res)
		return okResp(id, res)
	case <-callCtx.Done():
		s.mu.Lock()
		if _, stillPending := s.pendingQuestions[questionID]; stillPending {
			delete(s.pendingQuestions, questionID)
			s.resolvedQuestions[questionID] = true
			s.mu.Unlock()
			_, _ = s.store.Append(sessionID, []eventstore.EventInput{
				{Type: "question/answered", Data: map[string]any{"questionId": questionID, "answered": false, "reason": "cancelled"}},
			})
			return okResp(id, QuestionResult{QuestionID: questionID, Answered: false, Reason: "cancelled"})
		}
		s.mu.Unlock()
		res := <-entry.ch
		s.fixtures.RecordEffect(key, res)
		return okResp(id, res)
	}
}

func (s *Server) handleSnapshotCreate(id, rawParams json.RawMessage, sessionID string) *rpcResponse {
	key := effectFixtureKey("snapshot.create", rawParams)
	if s.mode == ModeReplay {
		if rec, ok := s.fixtures.GetEffect(key); ok {
			return okResp(id, rec)
		}
		return okResp(id, map[string]any{
			"ok":    false,
			"error": map[string]string{"code": "REPLAY_MISMATCH", "message": "no recorded snapshot.create outcome"},
		})
	}
	if s.store == nil || s.snapshots == nil {
		return errResp(id, -32603, "snapshot service unavailable", map[string]string{"code": "SNAPSHOT_UNAVAILABLE"})
	}
	var p struct {
		Turn  int               `json:"turn"`
		Step  int               `json:"step"`
		Phase string            `json:"phase"`
		Token *capability.Token `json:"token"`
	}
	if err := json.Unmarshal(rawParams, &p); err != nil || p.Turn < 0 || p.Step < 1 || (p.Phase != "pre" && p.Phase != "post") {
		return errResp(id, -32602, "snapshot.create requires integer turn, step >= 1, and phase pre|post", nil)
	}
	root := ""
	if len(s.roots) > 0 {
		root = s.roots[0]
	}
	digest, _, _, _ := s.foldedPolicy(sessionID)
	if err := s.verifier.VerifyAndConsume(capability.Expectation{
		SessionID: sessionID, EffectKind: "Snapshot", Op: "create", Resource: root, Write: false, PolicyDigest: digest,
	}, p.Token); err != nil {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "CAPABILITY_DENIED", "message": capabilityErrorMessage(err)}})
	}
	snapshotID := randomBrokerID("snap")
	if s.mode == ModeDryRun {
		res := map[string]any{
			"ok":         true,
			"simulated":  true,
			"snapshotId": snapshotID,
			"repoOid":    "dry-run",
		}
		s.fixtures.RecordEffect(key, res)
		return okResp(id, res)
	}
	label := fmt.Sprintf("snapshot %s turn=%d step=%d phase=%s", sessionID, p.Turn, p.Step, p.Phase)
	var repoOid string
	var err error
	if p.Phase == "pre" {
		repoOid, err = s.snapshots.CreateSnapshot(sessionID, root, label)
		if err == nil {
			s.resetStepSnapshot(p.Turn, p.Step, repoOid)
		}
	} else {
		hasActiveJobs := s.jobs != nil && s.jobs.ActiveCount(sessionID) > 0
		s.mu.Lock()
		sameStep := s.snapState.preOID != "" && s.snapState.turn == p.Turn && s.snapState.step == p.Step
		preOID := s.snapState.preOID
		uncontrolled := s.snapState.uncontrolled
		var dirtyPaths []string
		if sameStep && !uncontrolled && !hasActiveJobs && len(s.snapState.dirtyPaths) > 0 {
			dirtyPaths = make([]string, 0, len(s.snapState.dirtyPaths))
			for dp := range s.snapState.dirtyPaths {
				dirtyPaths = append(dirtyPaths, dp)
			}
			sort.Strings(dirtyPaths)
		}
		s.snapState = stepSnapshotState{}
		s.mu.Unlock()

		switch {
		case sameStep && !uncontrolled && !hasActiveJobs && len(dirtyPaths) == 0:
			repoOid = preOID
		case sameStep && !uncontrolled && !hasActiveJobs && len(dirtyPaths) > 0:
			repoOid, err = s.snapshots.CreateSnapshotPaths(sessionID, root, label, dirtyPaths)
		default:
			repoOid, err = s.snapshots.CreateSnapshot(sessionID, root, label)
		}
	}
	if err != nil {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "SNAPSHOT_FAILED", "message": err.Error()}})
	}
	if err := s.store.InsertSnapshot(eventstore.SnapshotRecord{
		SnapshotID: snapshotID,
		SessionID:  sessionID,
		Turn:       p.Turn,
		Step:       p.Step,
		Phase:      p.Phase,
		RepoOID:    repoOid,
	}); err != nil {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "SNAPSHOT_FAILED", "message": err.Error()}})
	}
	if _, err := s.store.Append(sessionID, []eventstore.EventInput{
		{
			Type: "snapshot/created",
			Data: map[string]any{
				"snapshotId": snapshotID,
				"turn":       p.Turn,
				"step":       p.Step,
				"phase":      p.Phase,
				"repoOid":    repoOid,
			},
		},
	}); err != nil {
		_ = s.store.DeleteSnapshot(sessionID, snapshotID)
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "SNAPSHOT_FAILED", "message": err.Error()}})
	}
	res := map[string]any{
		"ok":         true,
		"snapshotId": snapshotID,
		"repoOid":    repoOid,
	}
	s.fixtures.RecordEffect(key, res)
	return okResp(id, res)
}

func (s *Server) handleSnapshotRestore(id, rawParams json.RawMessage, sessionID string) *rpcResponse {
	key := effectFixtureKey("snapshot.restore", rawParams)
	if s.mode == ModeReplay {
		if rec, ok := s.fixtures.GetEffect(key); ok {
			return okResp(id, rec)
		}
		return okResp(id, map[string]any{
			"ok":    false,
			"error": map[string]string{"code": "REPLAY_MISMATCH", "message": "no recorded snapshot.restore outcome"},
		})
	}
	if s.store == nil || s.snapshots == nil {
		return errResp(id, -32603, "snapshot service unavailable", map[string]string{"code": "SNAPSHOT_UNAVAILABLE"})
	}
	var p struct {
		SnapshotID string            `json:"snapshotId"`
		Paths      []string          `json:"paths"`
		Token      *capability.Token `json:"token"`
	}
	if err := json.Unmarshal(rawParams, &p); err != nil || p.SnapshotID == "" || p.Paths == nil {
		return errResp(id, -32602, "snapshot.restore requires snapshotId and paths[]", nil)
	}
	digest, _, _, _ := s.foldedPolicy(sessionID)
	if err := s.verifier.VerifyAndConsume(capability.Expectation{
		SessionID: sessionID, EffectKind: "Snapshot", Op: "restore", Resource: p.SnapshotID, Write: false, PolicyDigest: digest,
	}, p.Token); err != nil {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "CAPABILITY_DENIED", "message": capabilityErrorMessage(err)}})
	}
	if s.mode == ModeDryRun {
		res := map[string]any{
			"ok":         true,
			"simulated":  true,
			"snapshotId": p.SnapshotID,
			"restored":   append([]string(nil), p.Paths...),
			"deleted":    []string{},
		}
		s.fixtures.RecordEffect(key, res)
		return okResp(id, res)
	}
	rec, found, err := s.store.GetSnapshot(sessionID, p.SnapshotID)
	if err != nil {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "SNAPSHOT_FAILED", "message": err.Error()}})
	}
	if !found {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "SNAPSHOT_NOT_FOUND", "message": "unknown snapshot: " + p.SnapshotID}})
	}
	root := ""
	if len(s.roots) > 0 {
		root = s.roots[0]
	}
	s.markStepUncontrolled()
	restored, deleted, rErr := s.snapshots.RestorePaths(sessionID, root, rec.RepoOID, p.Paths)
	if restored == nil {
		restored = []string{}
	}
	if deleted == nil {
		deleted = []string{}
	}
	if rErr != nil {
		return okResp(id, map[string]any{
			"ok":         false,
			"snapshotId": p.SnapshotID,
			"restored":   restored,
			"deleted":    deleted,
			"error":      map[string]string{"code": "SNAPSHOT_FAILED", "message": rErr.Error()},
		})
	}
	res := map[string]any{
		"ok":         true,
		"snapshotId": p.SnapshotID,
		"restored":   restored,
		"deleted":    deleted,
	}
	s.fixtures.RecordEffect(key, res)
	return okResp(id, res)
}
