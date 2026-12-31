package httpapi

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"ruyi.local/host/eventstore"
)

func TestTeamsHTTPAPI(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	_, _ = store.OpenSession("ses_1", []string{t.TempDir()}, "real")
	_, _ = store.OpenSession("ses_2", []string{t.TempDir()}, "real")

	srv := httptest.NewServer(New(Options{Store: store}))
	defer srv.Close()

	// Create team.
	resp, err := http.Post(srv.URL+"/teams", "application/json", bytes.NewReader([]byte(`{"teamId":"squad1","name":"Squad 1","ownerSessionId":"ses_1"}`)))
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusCreated {
		t.Fatalf("POST /teams = %d, want 201", resp.StatusCode)
	}

	// Add member ses_2.
	resp, err = http.Post(srv.URL+"/teams/squad1/members", "application/json", bytes.NewReader([]byte(`{"sessionId":"ses_2","role":"worker"}`)))
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("POST /members = %d, want 200", resp.StatusCode)
	}

	// Send cross-session message.
	resp, err = http.Post(srv.URL+"/teams/squad1/messages", "application/json", bytes.NewReader([]byte(`{"fromSessionId":"ses_1","toSessionId":"ses_2","body":"ping"}`)))
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusCreated {
		t.Fatalf("POST /messages = %d, want 201", resp.StatusCode)
	}

	// Create task, claim by ses_2, reject claim by ses_1, complete by ses_2.
	resp, err = http.Post(srv.URL+"/teams/squad1/tasks", "application/json", bytes.NewReader([]byte(`{"creatorSessionId":"ses_1","title":"Build API"}`)))
	if err != nil {
		t.Fatal(err)
	}
	var task struct {
		TaskID string `json:"taskId"`
	}
	_ = json.NewDecoder(resp.Body).Decode(&task)
	resp.Body.Close()
	if resp.StatusCode != http.StatusCreated || task.TaskID == "" {
		t.Fatalf("POST /tasks = %d task=%+v", resp.StatusCode, task)
	}

	resp, err = http.Post(srv.URL+"/teams/squad1/tasks/"+task.TaskID+"/claim", "application/json", bytes.NewReader([]byte(`{"sessionId":"ses_2"}`)))
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("claim by ses_2 = %d, want 200", resp.StatusCode)
	}

	resp, err = http.Post(srv.URL+"/teams/squad1/tasks/"+task.TaskID+"/claim", "application/json", bytes.NewReader([]byte(`{"sessionId":"ses_1"}`)))
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusConflict {
		t.Fatalf("duplicate claim = %d, want 409", resp.StatusCode)
	}

	resp, err = http.Post(srv.URL+"/teams/squad1/tasks/"+task.TaskID+"/complete", "application/json", bytes.NewReader([]byte(`{"sessionId":"ses_2","summary":"done"}`)))
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("complete by ses_2 = %d, want 200", resp.StatusCode)
	}
}
