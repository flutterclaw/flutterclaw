Read /tmp/claude-0/s/995877524076/scratchpad/agent-brief.md first, then /tmp/claude-0/s/995877524076/scratchpad/app-brief.md (rules for screens, words, pictures) and the end of /tmp/claude-0/s/995877524076/scratchpad/state/restart-note.md (tests, READY lines).

# Task: close open points
A reader compared 220 notes of the last days with the code. The points below are still open. Each has the place that shows it; look yourself before you believe it, because others have worked since. For each point: understand what the user would meet, repair it at the root and in the simplest way, write a test that failed before, and look at a picture where something visible changed. If a point turns out to be wrong or already done, say so with file:line. If you find the same mistake elsewhere, repair it there too.

Rules
- Texts: lib/words/parts/<feature>.arb with descriptions; `dart run tool/words.dart` afterwards. An editor (words_en) changes English texts in all features at this moment and somebody else owns features next to yours: read a file again right before you edit it, change only your lines, never write a whole file back from an older copy.
- Documents that describe a behavior change with it (docs/, docs/architecture/).
- No whole test suites; only your test files, through /home/user/lab/bin/heavy, in the background, with a TMPDIR of your own. Compile Kotlin with /home/user/lab/bin/kotlin-check.sh, Swift with /home/user/lab/swift-ios/bin/check-repo.sh. GitHub runs everything after the leader's next push.
- After each few points a line `READY <hh:mm> <files>` in your progress file, so that they can be committed. No commits of your own.
- Report at the end: per point one line (done how, test; or why not), what else you repaired, what only a real phone shows.
