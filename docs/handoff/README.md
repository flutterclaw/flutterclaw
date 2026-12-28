# Handoff: the renewal of FlutterClaw (28 Dec, about 05:00 UTC)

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
Since the first handoff (`f22e8f7`): `ci` is green in every job (first on `b2fee99`), the long answer that froze on Android is repaired, both journeys (`app`, `moving`) walk through on Android emulators, the tours of Android and iOS take their pictures, the README has them, and the native half-done tasks are in.
Every area that was half done had an agent of its own with a reviewer after it. Their work reaches this branch area by area as `git cherry-pick`; what is not in the log below is not done: settings, agents, chat, security, timeline, OpenClaw, Hermes.
Upstream pins: `tool/upstream/pins.json`.

## Plan, in order
1. **CI green** for the last commit. A Mac job that no Mac took after 15 minutes ends as `cancelled`: repeat it with `gh api -X POST repos/flutterclaw/flutterclaw/actions/runs/{run_id}/rerun-failed-jobs`.
2. Done: the frozen answer.
3. **Devices:** read the run `devices` of the last commit that touched `test/devices/**` or the scripts. "Moving in" with data of version 1 still has to pass on an iPhone simulator.
4. **Half-done tasks:** see State.
5. **Languages:** second readers for all 19 (brief `review-translation.md`, guides in `l10n/`), missing texts (`dart run tool/words.dart` counts them), old texts (`lib/words/old.json`), pictures through `languages.yml`.
6. **Not started:** performance and energy measured on devices (`briefs/app-performance.md`), `briefs/review-interaction.md`, accessibility, design directors with the pictures of the devices.
7. Small points: on iOS 26 a menu of the system does not hold the time of a notice (`NoticeCenter.menus`); a long title in a row breaks inside a word at 310 % (`FcRow`); the page of a group has the raw id as its title.
8. **Delivery:** README, CHANGELOG, CLAUDE.md, delete this folder, final report in Spanish including what changed in OpenClaw (`docs/architecture/since-version-1.md`).

## To tell the owner at the end
Not verified: real devices, signed IPA, migration of v1 data on a device, release sizes, speech recognition on iOS, real keys of Brave/Tavily/Slack/Discord. The official Hermes mobile app is closed source, untested. Translations are by AI, no native review. Plain HTTP on a LAN is unencrypted; the sandbox shares the phone's network. Play-to-`full` upgrade without data loss depends on the signature (`docs/release.md`). Privacy policy and export compliance need the owner. Analytics/Firebase were removed. Every push of the branch runs GitHub Actions. `flutter_inappwebview` is a beta pin. One lab agent once called the public host `env.sh` by an unquoted glob (throwaway token, no personal data).

## Working notes for the next session
Toolchain is not kept: Flutter 3.50.4 / Dart 3.14.4, Android SDK (compileSdk 37). Reference clones: NousResearch/hermes-agent and openclaw/openclaw at the pins. On 4 cores and 16 GB, more than about 6 parallel agents running tests stalls the machine; let GitHub run whole suites.
