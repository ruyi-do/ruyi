package httpapi

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"ruyi.local/host/eventstore"
)

func TestTeamStreamsHiddenFromSessionEndpoints(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	if _, err := store.OpenSession("ses_real", []string{t.TempDir()}, "real"); err != nil {
		t.Fatal(err)
	}

	srv := httptest.NewServer(New(Options{Store: store}))
	defer srv.Close()

	resp, err := http.Post(srv.URL+"/teams", "application/json",
		bytes.NewBufferString(`{"teamId":"alpha","name":"Alpha","ownerSessionId":"ses_real"}`))
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusCreated {
		t.Fatalf("POST /teams = %d, want 201", resp.StatusCode)
	}

	// Sanity: internal store still lists team stream (ListTeams depends on it).
	rawSessions, err := store.ListSessions(false)
	if err != nil {
		t.Fatal(err)
	}
	hasTeamStream := false
	for _, ses := range rawSessions {
		if ses.SessionID == "team_alpha" {
			hasTeamStream = true
		}
	}
	if !hasTeamStream {
		t.Fatal("expected internal team_alpha stream in store")
	}

	// GET /sessions must not leak team_alpha.
	resp, err = http.Get(srv.URL + "/sessions")
	if err != nil {
		t.Fatal(err)
	}
	var listBody struct {
		Sessions []struct {
			SessionID string `json:"sessionId"`
		} `json:"sessions"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&listBody); err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	foundReal := false
	for _, ses := range listBody.Sessions {
		if strings.HasPrefix(ses.SessionID, "team_") {
			t.Fatalf("GET /sessions leaked pseudo session %s", ses.SessionID)
		}
		if ses.SessionID == "ses_real" {
			foundReal = true
		}
	}
	if !foundReal {
		t.Fatal("GET /sessions missing real session ses_real")
	}

	// GET /sessions/summary must not leak team_alpha.
	resp, err = http.Get(srv.URL + "/sessions/summary")
	if err != nil {
		t.Fatal(err)
	}
	var sumBody struct {
		Summaries []struct {
			SessionID string `json:"sessionId"`
		} `json:"summaries"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&sumBody); err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	foundRealSummary := false
	for _, sum := range sumBody.Summaries {
		if strings.HasPrefix(sum.SessionID, "team_") {
			t.Fatalf("GET /sessions/summary leaked pseudo session %s", sum.SessionID)
		}
		if sum.SessionID == "ses_real" {
			foundRealSummary = true
		}
	}
	if !foundRealSummary {
		t.Fatal("GET /sessions/summary missing real session ses_real")
	}

	// Direct access to pseudo session returns 404 across all session endpoints.
	for _, tc := range []struct {
		method string
		path   string
		body   string
		want   int
	}{
		{http.MethodGet, "/sessions/team_alpha", "", http.StatusNotFound},
		{http.MethodPost, "/sessions/team_alpha/archive", `{"archived":true}`, http.StatusNotFound},
		{http.MethodDelete, "/sessions/team_alpha", "", http.StatusNotFound},
		{http.MethodGet, "/sessions/team_alpha/events", "", http.StatusNotFound},
		{http.MethodGet, "/sessions/team_alpha/stream", "", http.StatusNotFound},
		{http.MethodPost, "/sessions/team_alpha/prompt", `{"text":"hi"}`, http.StatusNotFound},
		{http.MethodPost, "/sessions", `{"sessionId":"team_hijack"}`, http.StatusBadRequest},
	} {
		var req *http.Request
		var rErr error
		if tc.body != "" {
			req, rErr = http.NewRequest(tc.method, srv.URL+tc.path, strings.NewReader(tc.body))
			if rErr == nil {
				req.Header.Set("Content-Type", "application/json")
			}
		} else {
			req, rErr = http.NewRequest(tc.method, srv.URL+tc.path, nil)
		}
		if rErr != nil {
			t.Fatal(rErr)
		}
		r, doErr := http.DefaultClient.Do(req)
		if doErr != nil {
			t.Fatal(doErr)
		}
		r.Body.Close()
		if r.StatusCode != tc.want {
			t.Fatalf("%s %s = %d, want %d", tc.method, tc.path, r.StatusCode, tc.want)
		}
	}

	// GET /sessions/search must not return team_alpha hits.
	resp, err = http.Get(srv.URL + "/sessions/search?q=alpha")
	if err != nil {
		t.Fatal(err)
	}
	var searchBody struct {
		Results []struct {
			SessionID string `json:"sessionId"`
		} `json:"results"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&searchBody); err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("GET /sessions/search = %d, want 200", resp.StatusCode)
	}
	for _, hit := range searchBody.Results {
		if strings.HasPrefix(hit.SessionID, "team_") {
			t.Fatalf("GET /sessions/search leaked internal stream %q", hit.SessionID)
		}
	}

	// GET /teams and GET /teams/{id} still work.
	resp, err = http.Get(srv.URL + "/teams")
	if err != nil {
		t.Fatal(err)
	}
	var teamsBody struct {
		Teams []struct {
			TeamID string `json:"teamId"`
		} `json:"teams"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&teamsBody); err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK || len(teamsBody.Teams) != 1 || teamsBody.Teams[0].TeamID != "alpha" {
		t.Fatalf("GET /teams unexpected: status=%d teams=%+v", resp.StatusCode, teamsBody.Teams)
	}

	resp, err = http.Get(srv.URL + "/teams/alpha")
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("GET /teams/alpha = %d, want 200", resp.StatusCode)
	}
}
