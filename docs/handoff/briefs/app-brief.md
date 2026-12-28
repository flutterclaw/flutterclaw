# Common brief for the developers of the screens (FlutterClaw 2.0)

You build a part of the new app in /home/user/flutterclaw/lib/features. Everything below the screens exists: the design
system `fc_design`, the client `fc_client` (chats, agents, routines, machines: this phone, Hermes and OpenClaw), the
administration of this phone `lib/local/this_phone.dart`, the capabilities `fc_phone`, navigation and shared parts
`lib/app`, words, fakes and a sample world for tests. You write pages out of these, words, and tests.

The goal of the product owner, literally: "the design must be aesthetically beautiful and the UI/UX must be spectacular,
a world class platform, following all design patterns of each platform": iOS = Human Interface Guidelines and Liquid
Glass, Android = the latest Material Design (3 Expressive). A page that merely works is not done.

## Read first
1. /tmp/claude-0/s/995877524076/scratchpad/agent-brief.md (environment, boundaries, code quality, progress notes). Where it
   says "your package", read "your files". Skip its list of documents.
2. /home/user/flutterclaw/docs/architecture/design.md, all of it. It decides structure, words and behavior.
3. The public API of what you use, in compact form (exact signatures with docs) in /tmp/claude-0/s/995877524076/scratchpad/api/:
   `app.txt` (navigation, shared parts, services), `design-base.txt` (components), `client.txt` (machines, chats, agents,
   routines), `fakes.txt`; and if your task needs it `local.txt` (ThisPhone), `runtime.txt` and `gateway.txt` (types behind
   ThisPhone), `phone.txt` (abilities and lending), `design-chat.txt` (components of the chat). Read them in ranges of 250 lines.
   Do not read the sources of the packages unless a question remains. They win over the digests when they differ.
4. Models for style and level: lib/app/parts/{agent_sheet,model_sheet,ask_card,lend_card}.dart, lib/app/needs_you.dart,
   test/app/parts/sheets_test.dart, test/support/{app_harness,sample_world}.dart and test/support/samples/*.

## Your files
- `lib/features/<yours>/**`, `lib/words/parts/<feature>.arb`, `test/features/<yours>/**`. The page classes exist as stubs:
  keep their names, files and constructor parameters, because `lib/app/pages.dart` builds them.
- You may ADD to `test/support/**` (samples, what a fake can do): small, additive edits with the Edit tool right after
  reading the place, because colleagues do the same at the same time. Never change what a sample says: others count on it.
- A real bug in `lib/app/**` or `packages/fc_design/**`: fix it if the fix is small and clearly right, run the tests of that
  part, and list it in your report. Anything larger: describe it in the report and work around it in your files.
- Do not touch `lib/main.dart`, other packages, the old app (`lib/core, lib/ui, lib/services, lib/channels, lib/tools,
  lib/data, lib/l10n, lib/generated`), docs or pubspec files. No new dependency. No git commands that change anything.

## Rules
- **Components.** Only `package:fc_design/fc_design.dart` and what is in `lib/app`; from Flutter only
  `package:flutter/widgets.dart` (no material, no cupertino). Never build a second version of something that exists there.
  Something missing: build it from the tokens in your feature (`context.colors`, `context.type`, `context.fc.shape`, `FcSpace`),
  and name it in the report. No literal colors, font sizes, radii or durations.
- **Where platforms differ, they differ.** The components do most of it. Think about the rest yourself: what a person who
  knows Apple's own apps, or Google's, expects here (order of buttons, place of the main action, swipe actions, context
  menus, sheets with a title and one confirming action on iOS; FAB, long press and top bars on Android).
  Use `context.fc.isApple` only for that, not for looks.
- **Words.** All text is in `lib/words/parts/<feature>.arb` (JSON; keys begin with the file name; ICU plurals; a `description`
  where a translator could misunderstand a short text; every placeholder declared with its type), then
  `dart run tool/words.dart`, then `context.words.featureKey`. One arb file per feature folder unless your task says otherwise.
  Typographic characters (“ ” ’ … ·). Sentence case. Verbs on buttons. Follow the table in design.md ("Words"). Nothing is
  glued together from parts. No English in Dart files. Dates, durations and sizes through `lib/words/{when,measures}.dart`;
  troubles through `context.words.trouble(...)`. Say what helps the user; delete every sentence that does not.
- **State.** Values that live elsewhere are watched: `ref.watch(fleetProvider)`, then `live.watch(context)` or `LiveBuilder`
  close to where the value is shown, so that a change rebuilds little. What is only about the page is state of the page.
  More than a few lines of logic go into a class of their own without widgets, with its own tests.
  Actions go through `attempt(...)` and `Acting`: a button cannot be tapped twice, a failure is said, nothing is lost.
  Never show something as done before it is done, unless you also show it being taken back.
- **All states are designed:** nothing there yet (with the one thing to do about it), loading (skeleton, only when it takes
  longer than a moment), partly loaded, machine not connected (what is remembered stays readable), refused, gone,
  read-only, very long names, hundreds of items, emoji and right-to-left names.
- **Not everything exists everywhere.** `machine.info.value.can(Ability.x)`, `machine.routines == null`: hide what a machine
  cannot do. Never show a dead control.
- **Destructive actions** say what is lost and use the verb on the button; what can be undone is done at once with *Undo*
  (`showFcNotice` with an action) instead of a question.
- **Large windows.** From 840 a list stands next to what it opens. Mark the open row with `context.showsBeside(spot)`.
  Text columns stay readable (`FcSpace.column`, `FcSpace.form`).
- **Accessibility** is not an extra: a label for every control without text, headings, one announcement for a result, order
  of focus, targets of 44 pt and 48 dp, 200 % text without loss, reduced motion, color never alone, right-to-left
  (`EdgeInsetsDirectional`, `AlignmentDirectional`, `TextAlign.start`).
- **Performance.** Long lists are built lazily (`FcSliverSection` and friends). Nothing animates and no frame is requested
  while nothing happens. No work in `build` that grows with the data. Dispose what you create.
- **Safety.** Text from agents, strangers and machines can lie: show it as theirs, never as words of the app, and pass it
  through `revealed(...)` of fc_core where it decides about a permission. Secrets are obscured, never logged, never put
  into a `Place`, and pasted ones are not kept.

## Tests, in test/features/<yours>/
- Behavior: what a user does and what the fakes were asked for (`app.thisPhone.calls`, `machine.calls`, `chat.sent`), failures
  (`nextTrouble`), double taps, states listed above, things that change while the page is open. A test that would not fail
  when the feature is broken is worth nothing.
- `pictures_test.dart`: every page and sheet of yours with `TestApp()..fillWithSamples()`, in `AppLooks.all` for the main pages
  and in at least `glass, materialDark, materialLargeText` for the small ones; plus empty and failed states;
  `await app.pump(tester, at: Place(...), look: look, picture: true)`, `expect(tester.takeException(), isNull)`,
  `await tester.shoot('<feature>/<page> ${look.name}')`. The files are in build/shots/.
- For the main pages also: `androidTapTargetGuideline`/`iOSTapTargetGuideline`, `labeledTapTargetGuideline`, and that no
  frame is scheduled at rest (`tester.binding.hasScheduledFrame` is false after settling with nothing running).
- Run: `cd /home/user/flutterclaw && TMPDIR=<your scratch dir>/tmp timeout -s KILL 170 /home/user/lab/bin/heavy flutter test -r
  failures-only test/features/<yours>` (create the TMPDIR; `heavy` lets three run at a time on this machine, so it may wait).
  Then `dart analyze --fatal-infos lib/features/<yours> lib/words test/features/<yours>` and `dart format`.
  Your scratch dir is /tmp/claude-0/s/995877524076/scratchpad/<your key>/ with a `tmp` in it.

## Look at what you made
Pictures decide. Open yours with the Read tool, at least one of each: glass, glassDark, material, materialDark,
materialLargeText, iPad or tablet. Judge like the design director of the platform: hierarchy (what do I see first?),
rhythm and alignment, spacing, one clear main action, wording, what is superfluous, what looks like a settings dump, what
an Apple Design Award or a Material showcase would do. Then improve it and look again, until you would show it to them.
At least two rounds. Write in your report what still bothers you.
(In the pictures the glass bars of iOS 26 are drawn by a stand-in, and Inter stands in for San Francisco.)

## Economy
Many work at the same time on 4 cores and 15 GB. Keep output short, read ranges, do not re-read what you wrote, do not run
`flutter analyze` on the whole app, never build with Gradle. Write your progress note after each page.

## Report (plain text, at most 60 lines, data for the coordinator)
- done: page by page, with what is special
- not done, or done differently from design.md, and why
- verified: commands with results, the pictures you judged and in which looks
- contract problems: file, what is wrong or missing, what you propose
- needs: what `lib/local`, `lib/host`, `fc_client` or the boot code must do so that your pages work in reality
- fixes you made outside of your files
- what still bothers you
