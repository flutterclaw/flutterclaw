app-welcome progress
- Welcome: done (lib/features/welcome, tests, pictures, 2 rounds).
- TalkPage: done (lib/features/talk: talk.dart loop, hearer, voice_queue, answer_reader, spoken, turn; talk_page.dart), 2 rounds.
- Contract additions: PhoneReady.movedIn, Speech.isInTalk + breaks, FakeSpeech, FcBarePage Material on Android,
  FcVoiceView: paused, status, onPicture, tap in every state.
- Trap: half-written files of colleagues can break `flutter test` in the repo. Private tree with stubs:
  scratchpad/app-welcome/mktree.py, run with scratchpad/app-welcome/t.sh <test paths>.
- All checks done, 246 tests pass in the real tree. Only the report was left.
