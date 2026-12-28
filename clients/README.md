# Clients

Status: not implemented. All clients are pure views over the host HTTP + SSE API (§8.1); session state lives in the host.

- `tui/`: Go (bubbletea) terminal client, milestone M6
- `cli/`: headless CLI (`ruyi headless ...`), skeleton starts in M2
- `web-ide/`: local Web / IDE adapter, milestone M6
