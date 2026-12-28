# Clients

All clients are stateless pure views over the host HTTP + SSE API (§8.1); session state lives exclusively in the host EventStore.

- `tui/`: Go MVU terminal client (milestone M6, implemented)
- `cli/`: headless CLI (`clients/cli/ruyi.ts`, implemented)
- `web-ide/`: local Web / IDE adapter SDK (`client.ts`) and UI (`index.html`, implemented)
