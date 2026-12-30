package eventstore

import "testing"

func TestAdmitInputDeterministicIDForIdempotencyKey(t *testing.T) {
	store, err := Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	if _, err := store.OpenSession("ses_det_a", []string{"/tmp"}, "real"); err != nil {
		t.Fatal(err)
	}
	if _, err := store.OpenSession("ses_det_b", []string{"/tmp"}, "real"); err != nil {
		t.Fatal(err)
	}

	first, deduped, err := store.AdmitInput("ses_det_a", "steer", "prompt", "idem-det-1", map[string]string{"text": "hello"})
	if err != nil || deduped {
		t.Fatalf("first admit: deduped=%v err=%v", deduped, err)
	}
	second, deduped, err := store.AdmitInput("ses_det_a", "steer", "prompt", "idem-det-1", map[string]string{"text": "hello"})
	if err != nil || !deduped {
		t.Fatalf("second admit should dedupe: deduped=%v err=%v", deduped, err)
	}
	if first.InputID != second.InputID || len(first.InputID) <= len("inp_") {
		t.Fatalf("deterministic input ids mismatch: %q vs %q", first.InputID, second.InputID)
	}

	otherSession, _, err := store.AdmitInput("ses_det_b", "steer", "prompt", "idem-det-1", map[string]string{"text": "hello"})
	if err != nil {
		t.Fatal(err)
	}
	if otherSession.InputID == first.InputID {
		t.Fatalf("different sessions must not share derived input id %q", first.InputID)
	}

	otherKey, _, err := store.AdmitInput("ses_det_a", "steer", "prompt", "idem-det-2", map[string]string{"text": "hello"})
	if err != nil {
		t.Fatal(err)
	}
	if otherKey.InputID == first.InputID {
		t.Fatalf("different keys must not share derived input id %q", first.InputID)
	}

	noKey1, _, err := store.AdmitInput("ses_det_a", "steer", "prompt", "", map[string]string{"text": "x"})
	if err != nil {
		t.Fatal(err)
	}
	noKey2, _, err := store.AdmitInput("ses_det_a", "steer", "prompt", "", map[string]string{"text": "x"})
	if err != nil {
		t.Fatal(err)
	}
	if noKey1.InputID == noKey2.InputID {
		t.Fatalf("empty idempotency key should use random input ids, got %q twice", noKey1.InputID)
	}
}
