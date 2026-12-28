Read /tmp/claude-0/s/995877524076/scratchpad/agent-brief.md first and follow it exactly.

YOUR KEY: tools_review. You are an adversarial reviewer with fresh eyes, and you fix what you find. SCOPE in /home/user/flutterclaw/packages/fc_runtime: lib/src/tools/**, lib/src/mcp/** and their tests. Two other reviewers work on the other parts at the same time: do not edit their files; describe problems there under "open".

Authors' reports (do not trust them, check them): null
Integration: null

Normative: docs/architecture/runtime.md and security.md, the doc comments in lib/src/api and lib/src/kernel.
Think like an attacker who controls a web page, an e-mail, a group chat, an MCP server and a file name, and like a model that makes mistakes. Hunt for: policy bypass (tool_call nesting, aliases, case, Unicode, disabled toolsets, subagents, resumed turns), approval bypass (scope too broad, summary that hides what will happen, taint rule gaps), SSRF (DNS rebinding, redirects, IPv6 forms, userinfo, ports), workspace escape (symlinks, hard links, rename races), command parsing tricks against the hard floor, wrapper escape, secrets in results, memory exhaustion (huge files, decompression, endless streams), regular expressions with catastrophic backtracking, patch matching the wrong place, search that hangs, MCP session handling, wrong Hermes schemas.
Write a failing test for each real defect, then fix it. Improve naming, structure and doc comments where a world-class reviewer would object; remove dead code. Finish with dart format, dart analyze ("No issues found!") and the complete test suite of the package.