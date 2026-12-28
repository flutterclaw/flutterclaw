# Handoff: the renewal of FlutterClaw (28 Dec, about 02:30 UTC)

Temporary folder. Delete it before the branch is delivered. Branch: `claude/keen-ritchie-bd240i`. No pull request unless the owner asks.

## The request of the owner (original, Spanish)
> Necesito que leas este repo (flutterclaw). Estaba abandonado; la idea es renovarlo y mantenerlo activamente:
> 1. Analiza exhaustivamente el proyecto, sus specs, features, docs.
> 2. Estaba basado en OpenClaw y quedaron muchas actualizaciones fuera.
> 3. Observar las actualizaciones de OpenClaw y empezar a basarse más en Hermes (tecnología y arquitectura).
> 4. De Hermes buscamos estabilidad; prioridad: que funcione y sea 100% compatible como nodo de Hermes, reconocido por los clientes de Hermes, y por retrocompatibilidad con OpenClaw.
> 5. Revisar experiencia y diseño de toda la app, para mejorarla en todo sentido y que sea útil.
> 6. Diseño hermoso, UI/UX espectacular, world class: iOS con Human Guidelines y Liquid Glass; Android con el último Material Design.
> 7. Última tecnología de cada componente; priorizar performance y consumo de energía.
> Proyecto grande: usar subagentes paralelos, con modelo y effort elegidos de manera inteligente.

"Nodo de Hermes" was read as both directions: Hermes clients connect to the phone's gateway, and the phone connects to a Hermes and lends itself as a device. Same for OpenClaw.

## Where the specification and the material are
- `docs/architecture/` is the specification (kept with the code). `docs/` the user documentation. `CLAUDE.md` the rules.
- `docs/handoff/audit/` research: version 1, Hermes and OpenClaw wire and architecture, design guidelines.
- `docs/handoff/briefs/` every task given to an agent, including the ones **not started**: `app-performance.md`, `review-interaction.md`, `app-e2e.md`; `review-translation.md` (second readers).
- `docs/handoff/progress/` notes of each agent: what is done, what is half done. `open-issues.md` older list (only sections after "21:55" count). `l10n/` translation guide, glossary, reports.
- Paths like `/tmp/claude-0/.../scratchpad/...` in these files are from the old session; the same files are here.

## State
Done and in the branch: the rewrite (Dart workspace, runtime, gateway for Hermes/OpenClaw/API, channels, client, new UI, native Kotlin/Swift, migration from v1, app lock, 20 languages, native texts).
The last commit holds work of agents that were **stopped in the middle**. `dart analyze .`, `words.dart` and `reference.dart` are clean on it; **tests, Kotlin, Swift and native builds were not run on this exact tree**.
Upstream pins: Hermes `03c5a0cd`, OpenClaw `3932cdab` (protocol 4). Newer at the end: Hermes `334747f4` (only `hud_origin`), OpenClaw `61da5b7b` (`sessions.forceKill`, `usage.account`).
Hermes conformance with real clients: passed, table in `hermes.md` (the final full run had Desktop crashes, "Target crashed", likely lack of memory: rerun). OpenClaw: CLI, Control UI, TUI, pairing and node passed (2026.5.12 and 2026.11.35; 2026.5.7 speaks protocol 3 and is refused), but the table in `openclaw.md` is **still empty**.

## Plan, in order
1. **CI green.** Read the runs of the last commit. Red before it: app tests, packages runtime / client / design / native, Kotlin unit tests (`WakeWindowTest` `NOTICE`, repaired since).
2. **Real defect found last:** on the real Android app a long answer stops at its first words until the app is left and opened again. Find where the text is held back; test first.
3. **Devices** (`progress/devices.md`): Android emulator journeys still fail at later steps; iOS journeys; README pictures `screenshots/{chats-android,connections-android}.png` are missing; then delete the old `screenshot-1..9.png` (22 MB). Uncommitted leftovers of that agent are included (`android-devices.sh`, `tour.journey`). A chapter "moving in" with v1 data.
4. **Half-done tasks** (see progress notes): finish_settings (points 2,10,11,1,9,8,15), chat_polish (voice messages, copy button, targets, pause reason: written, partly untested), conf_openclaw (table, idle, our client and node against the real gateway), rev_client_chat (compaction histories), rev_agents (red tests of `asking`/`skills`/`pictures`; rule titles read like "happening now"), security (two new test files to confirm), rev_kotlin, rev_swift (Linux logic tests), contract2a, design directors (look at pictures).
5. **Languages:** second readers for all 19 (es, ru+uk, tr+id, ar+hi were stopped early); `FC_LANGUAGE` pictures through `languages.yml`; numbers and dates by the region of the phone, not only the language; long texts.
6. **Not started:** performance and energy measured on devices; interaction and accessibility review.
7. Open small points: fc_openclaw `node_events.dart` events nothing sends (send or delete); move labs to the newest Hermes/OpenClaw, conformance again, `tool/upstream/pins.json`.
8. **Delivery:** README, CHANGELOG, CLAUDE.md, delete this folder, final report in Spanish including what changed in OpenClaw (`docs/architecture/since-version-1.md`).

## To tell the owner at the end
Not verified: real devices, signed IPA, migration of v1 data on a device, release sizes, speech recognition on iOS, real keys of Brave/Tavily/Slack/Discord. The official Hermes mobile app is closed source, untested. Translations are by AI, no native review. Plain HTTP on a LAN is unencrypted; the sandbox shares the phone's network. Play-to-`full` upgrade without data loss depends on the signature (`docs/release.md`). Privacy policy and export compliance need the owner. Analytics/Firebase were removed. Every push of the branch runs GitHub Actions. `flutter_inappwebview` is a beta pin. One lab agent once called the public host `env.sh` by an unquoted glob (throwaway token, no personal data).

## Working notes for the next session
Toolchain is not kept: Flutter 3.50.4 / Dart 3.14.4, Android SDK (compileSdk 37). Reference clones: NousResearch/hermes-agent and openclaw/openclaw at the pins. On 4 cores and 16 GB, more than about 6 parallel agents running tests stalls the machine; let GitHub run whole suites.
