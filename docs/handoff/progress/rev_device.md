# rev_device (review part B: the phone's abilities)

Helpers: scratchpad/rev_device/{t.sh,d.sh,ed.py}. Nothing here is committed.

## Done (read, repaired, tested)
- permissions: question or check that never answers no longer blocks all others; `ensure` says "no answer".
- body/place: activity tool on Android (steps without history), best iOS fix, health totals grouped, health in background / locked.
- personal: calendars and reminders checked against the plugins; contacts searched in another isolate (5,000 contacts were 130 to 420 ms on the UI isolate); a read back that fails after a write is no failure of the write (contacts, events, reminders).
- camera/outside: outside/lost_answer.dart (Android window gone while a picker or share sheet is open: the plugin never answers, the camera stayed "busy" for ever); limits for every step of the camera; scan ends with its call.
- everyday: `open app` offered on Android although it can never work outside of screen control: `Apps.opensAlone`; apps only where fc_native has them.

## Next
speech, web, lending use, files (temporary), words, open-issues of my part, whole folders, report.

## For the report
needs: fc_native DevicePermission.limited (photos); reminder by id; openApp without session; Swift alarm words; Composer notOnScreen code; calendar_tool schema words "or move it".

## Slices 7-9 (speech, web, lending, files)
- speech: recognizer question/listen have an end; test split into phone_speech_test, listening_test, speech_bench.
- web: every system call has an end, page of a failed start is closed; tests in profiles_test.
- fc_phone: play_url asks WebAddresses (home addresses refused, `deviceTools({addresses})`); base64 of films/photos/uploads on
  another isolate (phone/encoded_file.dart); contacts search and camera photos say when the user shares only a part
  (`ToolRequest.seesOnlyPart`); calendar_id words.
- lib/device/camera/temp_files.dart: `tidy()` at start (phone_on_device) also removes what image_picker, file_picker, share_plus leave
  in the Android cache after a day.
- reminders: test for a save whose reading back fails.
- Left: mutation spot checks, whole run of test/device (log rev_device/all.log), report.
- camera: a film with sound is refused while the user speaks to the app (`isMicrophoneInUse`), test in camera_test.
- Mutation check of 14 safety lines in fc_phone: 12 killed; the two that survive are second lines (page_script refuses secrets as
  well; the gate's token fires when an ability is taken back).
- For boot: PhoneTools gets no `media:`, so pictures of pages/screens point into the temporary folder.
- Done: test/device + cards_over_the_wire 258 pass, fc_phone 736 pass; report handed in.
