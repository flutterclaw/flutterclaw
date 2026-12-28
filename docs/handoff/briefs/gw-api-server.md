# The API server of Hermes and MCP. YOUR KEY: gwa
You own: lib/src/api/**, lib/src/mcp/**, test/api/**, test/mcp/**. ApiServerModule is registered already on its own port (8642, off unless gateway.peer_api is on).

Read: audit/hermes-peers-api.md sections 1 to 11, 15, 22 to 24 (13 and 14 belong to a colleague); audit/hermes-lab.md 11 and /home/user/lab/hermes/traces/api. Reference: /home/user/nousresearch/hermes-agent/gateway/platforms/api_server*.py and hermes_cli peer command.

1. General rules of §3: Bearer key only (Authenticator.ofApiKey; kind peerKey or an access key), error envelope, limits, headers, SSE framing with keep-alive, `/p/<profile>/…`.
2. P0: /health, /v1/health, /health/detailed, /v1/models, /v1/capabilities (truthful), /api/model/options, /v1/skills, /v1/toolsets, sessions REST with chat and chat/stream (§8), runs with events, approval, stop, idempotency and reconnection (§7), /v1/chat/completions with streaming, images, tool progress and session headers (§5).
   Everything goes through the runtime's prompts, so a run is a durable admission and survives a disconnect. Concurrency limit per §22. A peer sees only its own sessions, never approves, and runs with Surface.peer.
3. P1: /v1/responses (§6) in the subset the reference documents; the phone as MCP server on `/mcp` of this port (Streamable HTTP, current protocol version with fallback to 2025 versions) with the tools of §15.1, using ToolService.invoke and the runtime services, same key.
4. Jobs (§8.5) only if small.
Tests: every endpoint with success, wrong key, malformed and oversized bodies; streams compared with the recorded ones; client disconnect in the middle of a run; two runs at once; the exact sequence of `hermes peer add` and `hermes peer` calls (§9.2). When LocalRuntime works, run the real CLI of the lab as a peer client against your server on a free port
(HERMES home in your scratch directory, never the lab's) and report the result. For MCP use the Python package `mcp` as a client if it is installed in a lab virtual environment, otherwise a scripted client.
