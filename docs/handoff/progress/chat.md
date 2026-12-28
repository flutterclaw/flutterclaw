# chat (fc_design/lib/src/chat) progress
Done: everything in the brief. markdown, transcript, output, work, messages, attachments, cards, composer, empty, voice.
Tests: test/chat (behavior: composer, cards, messages, output, markdown, transcript; pictures: *_shots_test.dart).
Last run: 98 + 12 passed, dart analyze clean. Run the conversations test on its own: all together exceeds 170 s.
Decisions: Allow has the color of the app, not of the agent. The composer hands over the draft and clears itself.
Open: view.dart (528 lines), blocks.dart, transcript.dart and composer.dart are above 400 lines; iOS image paste from the
context menu needs a native item; voice and glass have never been seen on a device.
