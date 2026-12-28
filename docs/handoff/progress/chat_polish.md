# chat_polish (brief: briefs/chat-polish.md)
Design of point 1: lib/app/services/recordings.dart (interface Recordings, one at a time) -> lib/device/speech/phone_recordings.dart (just_audio via RecordingMachine, SoundUse.recording in SoundDesk, copies through TemporaryFiles, iOS copy through native.hearing.playable)
-> FcVoiceMessage in fc_design/chat/attachments/voice_message.dart (StepClock while playing) -> lib/features/chat/views/recording_view.dart. No waveform: no levels are known.
Decisions: after a call it stays paused; pressing play ends dictation (words kept) and reading aloud; talk refuses.
02:25 written, untested: 1 (all layers wired incl. boot, test/device/speech/recordings_test.dart queued), 2 (output/lasting_head.dart), 4 (bar_apple, bar_material: chevron only for a menu; design.md)
Run tests with scratchpad/chat_polish/run.sh <name> <dir> <tests>; logs next to it.
03:10 written: 3+air (transcript/edge_reach.dart, messages/frame.dart), 5 (runtime `until`/`limited`, gateway waits_for/retry_at, client reasons limit/network/phone, words, tests, hermes.md); `WorkPause.detail` removed
