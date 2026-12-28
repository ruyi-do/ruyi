# TUI client

Implemented as a zero-dependency Go MVU (Elm/Bubbletea-style Model-Update-View) client (`client.go`, `model.go`, `main.go`, `model_test.go`) connecting to the host over localhost HTTP + SSE. Owns no session state.

Note: uses Go stdlib (no third-party `charmbracelet/bubbletea` dependency fetch required for offline builds). Verified with `go test -v ./...` and `go build`.
