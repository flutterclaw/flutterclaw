Read /tmp/claude-0/s/995877524076/scratchpad/briefs/review-screens.md completely and do what it says for: lib/features/agents/** (agents, their files, memory, skills, the pages "What it can do" and "When it asks"), its words (agents.arb, toolset.arb, ability.arb) and test/features/agents/**. Your key: rev_agents. Its developer has just finished: read /tmp/claude-0/s/995877524076/scratchpad/progress/app-agents.md for what they know to be open. Also read the end of /tmp/claude-0/s/995877524076/scratchpad/state/restart-note.md (tests, READY lines).

In addition:
- "When it asks" (asking_page.dart) lists the standing answers. Rules that belong to a routine appear there without saying so. And it lacks the setting `approvals.tools` (allow, ask or deny by tool or pattern; it counts for all agents; the strictest rule wins; packages/fc_runtime/lib/src/tools/policy and docs/architecture/security.md): give it a simple form for people (for every group of tools: "Allow", "Ask", "Never"), and the patterns under "More".
- Rows of the list at 412 dp must not wrap the second line; at 200 % they may.
- An agent of a real Hermes or OpenClaw server: every action that the protocol does not have is not there, and nothing says that something was saved when the server refused it. Look into packages/fc_client/lib/src/{hermes,openclaw} for what each kind can.
- Several people may edit lib/features and the words at the same moment (words_en edits English texts of all features): read a file again right before you edit it.
Do not run whole suites; only your test files, through /home/user/lab/bin/heavy, in the background.

# State of 28 December, 01:25 UTC
Read /tmp/claude-0/s/995877524076/scratchpad/briefs/finish-common.md as well: its rules about git, tests and the shared computer replace older ones. The setting `approvals.tools` has its part on the page now (read and remove). Left open by the developer, yours to finish, in all layers:
- lib/local/api/agents.dart: `Memories.size` counts 1 character between entries where the runtime counts 3; `writeDocument` has no base revision, so a change by the agent in the same instant is overwritten (pass the base, refuse with `changed`); lib/local/api/storage.dart `TrashItem` has no agent id, Undo finds it by kind and name; lib/local/node/trouble_of.dart: "not text" and a real refusal are the same kind.
- packages/fc_runtime/lib/src/services/skills: the findings of skill_scan.dart stay English where the user decides about trust (`say('…')` with a literal); `SkillInfo.unavailableReason` is a sentence without a key, so a skill that lacks Linux cannot lead to its setup; skill_library.dart hides files that begin with a dot, although the check may have warned about one of them.
- A text field in an app in English does not turn right-to-left for Arabic input (fc_design); on Android a notice can cover the menu of the add button; "The machine is starting" is also said about this phone.
- docs/architecture/design.md does not mention the rules for all agents.
- The developer's pictures: /tmp/claude-0/s/995877524076/scratchpad/app-agents/shots (379). Real pictures of an iPhone: /tmp/claude-0/s/995877524076/scratchpad/devices/dl/i2/.
