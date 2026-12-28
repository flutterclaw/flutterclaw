# channels-core REVIEW in progress (developer finished; reviewer owns lib/src/{core,adapter}, test/{core,adapter})
Planned fixes (each with a regression test in test/core/review_*_test.dart or the matching file):
F1 crash after preview became the answer: cleanUp deleted the answer -> take preview out of PreviewLog before send
F2 batch submission id = all ids joined, so a half repeated batch is not taken for stored
F3 answer to a question that is over by then was lost -> becomes a message
F4 /approve says Allowed although too late
F5 canSend true while suspending/stopping
F6 close() waits for verify (30 s) and long commands
F7 second tap overwrites the outcome
F8 group: continuation parts without mention join the open batch
F9 adapter Errors: unhandled async / poison message loops for ever
F10 admissionConflict -> no apology; F11 header FormatException; F12 hidden characters in approvals, names of strangers
Then: day-long reconnect simulation, Telegram end-to-end test, maintainer pass.
05:35: F1-F12 implemented with tests in test/core; endurance_test, telegram_end_to_end_test added (debugging the approval restart test).
NOTE for the reviewer of the adapters: telegram_receiver waits for `receive` of one batch before the next getUpdates, so a long text or album whose
parts arrive in separate getUpdates answers never becomes one prompt (core waits 600 ms, Telegram asks again only after that).
05:50: all F fixes done and mutation-checked (scratchpad/channels-core/mutate.py), crash_test, state_changes_test green. Left: policy property test,
split questions.dart (<400 lines), maintainer pass, whole-package run, report.
DONE: whole package format, analyze, 516 tests green; only the final report is left.
