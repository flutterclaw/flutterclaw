# Checks on real phones

What tests on a computer cannot prove: permissions, windows that Android takes away, cameras, microphones, other apps and the
clock of the system. Go through this list before a release, on one iPhone and one Android phone unless a step names one of them.
Every step says what must happen.

## Permissions

1. For location, contacts, calendar, camera and microphone: refuse, allow, and leave the question with the home gesture.
   After leaving one, ask an agent for something else. The next question appears within two minutes.
2. Take a permission away in the system's settings while the app runs, then ask again. The agent says what is missing.

## What the phone knows

3. Ask "Where am I?" indoors and outdoors, with the precise and with the approximate location.
4. Ask "What did I do today?" Android gives steps, the iPhone gives activity.
5. Compare a week of health data with the system's health app, if possible with a day on which the clock changed. Ask again
   with the app in the background and with the iPhone locked. The reason it gives is right.
6. Create, move and delete an all-day event and one with a time. Look at them in the system's calendar, then again in another
   time zone.
7. iPhone: create, change, tick off and delete a reminder, one with a time and one for a whole day. Then choose the Buddhist
   calendar under Settings, General, Language & Region, and create one more. The app goes on, and the date is right in the
   reminders app.
8. Set an alarm and a timer, with the phone on silent. On an iPhone with iOS 26 do it as the first thing after installing the
   app: the system asks once, and both ring under the name they were given.
9. Search in a large address book while scrolling in a chat. Nothing stutters. On iOS 18 and later share only some contacts
   and search for one that is not shared. The agent says that it sees only some.
10. Share only some photos, then ask for the newest photo. The agent says that it sees only some.

## Windows and pictures

11. Android: open the camera, the photo picker, the file chooser and the share sheet, each from an agent and from the chat.
    Swipe the app away in Recents, come back, wait five seconds and try again. It works. Repeat with "Don't keep activities"
    switched on in the developer options.
12. Let an agent take a picture and a film. Press Stop, go back, leave the app, take a call. The light of the camera goes out
    each time. Photos are upright.
13. Let an agent open the scanner, then stop the agent. The page closes.
14. Android: pick a photo, wait more than a day, start the app and look at the size of its cache in the system's settings.
    The photo is gone.
15. Android: open the camera from the composer, end the app with `adb shell am kill ai.flutterclaw.flutterclaw`, take the
    picture and confirm it. The app starts again, and the picture is in the composer. Do the same with the photo picker.

## Voice and sound

16. Dictate while an agent wants to film with sound. The film is refused, the dictation goes on.
17. Android: leave the question for the microphone by swiping the app away. Then dictate, and have something read aloud.
18. Play music in another app, start a talk and end it. The music comes back. Repeat with a call, and with headphones pulled
    out.
19. Ask to play `http://192.168.1.1/a.mp3`. It is refused. A public file plays.
20. Settings, Voice: play the sample at 1x, 1.5x and 2x with a stopwatch. 2x takes about half as long as 1x, on both
    platforms and with a voice of high quality too. Press Stop in the middle of a word: it is silent at once.
21. Have a long answer read. There is no gap between the sentences, the orb moves with the words, and music that played
    before gets loud again only at the end. Do the same with Bluetooth headphones and with the phone on silent.
22. iPhone: download a voice of better quality under Settings, Accessibility. It is the first of its language in the list. A
    personal voice is not in the list. With VoiceOver on, an answer is still read with the voice and the speed chosen in the
    app.
23. Android: choose another speech engine in the settings of the phone, then have something read without closing the app. The
    new engine reads. Then turn all engines off: the app says that it cannot read aloud, and does not hang.
24. Android: choose a voice that needs the network, go offline, and have something read. The app says why it does not.
25. Android: a minute after something was read, `adb shell dumpsys activity services TextToSpeech` shows no connection of
    FlutterClaw.
26. Settings, Voice, *Language you speak*: the list has the languages in which dictating works, also those without a voice.
    It opens within some seconds on a phone without Google's app too.

## Web and other apps

27. Let an agent open a page and hand it to you. Sign in, close it. Another agent is not signed in there. Ask for
    `http://192.168.1.1`. It is refused.
28. Android: ask for a picture of a page with a card number typed in. It shows dots.
29. Android, edition `full`: start the screen control and press Stop, then lock the phone. Both end it at once. Try a bank
    app, a password field, the settings of FlutterClaw and the accessibility switch. All are refused.
30. Let an agent read the clipboard on iOS and on Android 12 or later. The notice of the system appears only then.
31. Copy a picture and then a file in another app, and paste each into a chat. Both arrive with a picture and a name. On iOS
    the system asks first. Copied text is pasted as text, also when it was selected on a page in Safari or in a note.
32. Android, edition `full`: without the screen control, ask an agent to open another app. It opens. Ask for a bank app or
    for the settings by name. It is refused.
33. Android, edition `full`: while the screen control works in an app, let a question for a permission appear. The agent
    touches nothing and looks again.
34. Android: ask for the pages of the settings for Wi-Fi, Bluetooth, location, display, sound and battery. Each opens. Let an
    agent set the volume, and vibrate the phone while another app is in front. The volume bar appears and the vibration can
    be felt.

## Notices and work in the background

35. Two agents ask something at the same time. Each notice, and on iOS also the picture at its side, shows the orb of its
    agent in its own colors, never the same one.
36. Android: swipe the app away, or let the developer options end it, then press a button of a notice that is still there.
    The answer arrives once, also when the phone is offline for a while. On the iPhone answer from the lock screen with the
    app ended.
37. Android: let an agent work while the notice "Your agents can be reached" is there. It stays the only one, and shows the
    progress. When the work ends, it says again that the agents can be reached. Let a second agent work at the same time.
    That one has a notice of its own.
38. Android: let a routine run every hour through a night with the phone lying still. It is late by what
    docs/architecture/energy.md says, and never missing.
39. Android: while an agent works in the background, end the app with `adb shell am crash ai.flutterclaw.flutterclaw`, then
    open it. "This phone" says that the agents were stopped, and why.
40. Show the code of an OpenClaw computer as a picture and scan it with the camera app of the phone. FlutterClaw opens with
    the page that connects a machine, filled in, and connects nothing by itself. Do it with the app closed and with it open.
41. Android: sign in with a model provider in the browser tab, and take three minutes for it. The app is still there
    afterwards and takes the answer.
42. iPhone: let an agent open `http://neverssl.com` in its browser. The page appears.

## Documents

43. Let an agent read a PDF with text, one with a password (without it, with a wrong one and with the right one), a scan, and
    one with pages that are turned to the side. Pictures of pages stand upright on white. On Android 8 to 11 the agent says
    that it can only look at the pages; on 12 to 14 that depends on the system updates of Google Play; from 15 on it reads
    the text.
44. Voice notes: send one from Telegram and one from Signal with an account of OpenAI, Groq or Gemini connected. The agent
    answers what was said, and the words stand in the chat. Then set `stt.provider` to `local` on an iPhone and on Android 13
    or later: the same happens in flight mode, once the voice note has arrived. Send a long one and write `/stop` at once: it
    stops.
45. iPhone with `local`: before the first dictation the agent says that it cannot hear, and no question of the system
    appears. After dictating once, it hears. Do the same with the phone in a language that has no offline dictation: it says
    so again.
46. Pictures: ask for one in the app and in a messenger, then ask to change it. Both arrive as pictures.

## Starting, ending and deleting

47. Android: restart the phone with *Always available* on and do not unlock it. After unlocking, without opening the app, the
    notice "Your agents can be reached" appears and a messenger is answered.
48. iPhone: restart it, leave it locked, and wait for a routine or a background refresh. After unlocking, all settings of the
    app and all accounts are as before.
49. Android: press *Stop* in the notice of the service, then connect and disconnect the charger. The service stays off until
    the app is opened.
50. *Delete everything* while an agent works and Linux is installed. Welcome appears, and the app can be set up again without
    closing it. Repeat it and end the app in the middle. The next start finishes and shows Welcome.
51. Update from version 1 with a full phone. *Start without the old data* works, the page about storage offers the old data,
    and with enough space it comes over.
52. Bring a backup of the system (Google or iCloud) to another phone. The app starts and asks for the accounts again; it does
    not end or wait.
53. With *In the local network* on, mobile data on and Wi-Fi off, look at the addresses on the page about connections. None
    belongs to the mobile network. Turn on Wi-Fi: its address appears, and a client connects.
54. Android: dictate without a network on a phone without offline dictation. The app says that dictation needs the internet.

## The lock of the app

Turn it on in *Settings, Privacy*, with *Ask again* at *Every time*. Use a phone with a face, one with a fingerprint and one that
has only a code. An Android phone before version 11 is worth its own round, because there the question may be a page of the system.

55. The switch has the name of what the phone has. Turning it on asks once, and stopping the question leaves it off.
56. End the app and open it. The page with the orb asks by itself. Cancel: it stays quiet, and *Unlock* asks again. Use a
    wrong finger or face until the phone gives up: the code of the phone still opens it.
57. Open a chat with a sheet above it and type something. Go to the app switcher: the picture shows the symbol and no text,
    on Android also in the list of recent apps. Come back: no frame of the chat can be seen (record the screen and step
    through it). After unlocking, the sheet and the text are there.
58. Attach a photo with the camera, pick a file, sign in to a provider in the browser, answer a question for a permission.
    None of them asks again. Then tap a link in a chat and come back at once: now it asks. Do the same with the page of the
    system settings, and with the camera left open for more than five minutes.
59. Set 15 minutes. Leave the app, set the clock of the phone one day back, wait 16 minutes and come back: it asks.
60. While it is locked, share a file to the app, tap a notice and open a `flutterclaw://` link. Nothing is shown before it is
    unlocked, and then the file is in the composer. *Don’t allow* and *Stop* in a notice work without unlocking. *Allow* opens
    the app, asks, and then shows the request, which is still open. *Reply* at a message and at a question with choices does
    the same: there is no field for text, and nothing was answered.
    Turn the lock on and off while a message of an agent is among the notices, and leave the app each time: its button
    changes without a sound. Then end the app with the lock off and a message among the notices, start it from its icon, turn
    the lock on, leave, and answer in the old notice: nothing is sent, a notice says so, and the text is in the composer.
61. While it is locked, turn on VoiceOver or TalkBack and swipe through the page: name, button, nothing else. On Android the
    gesture for back leaves the app. A keyboard reaches only the button.
62. Leave the app while an alert of iOS is open ("Delete this chat?"). On the way back it is gone and nothing was deleted.
63. While it is locked, ask an agent through Siri: it says that the app is locked. A shortcut for a routine works.
64. With the app open for more than a minute, make an access key, a backup, and *Delete everything* up to the last step. Each
    asks, and stopping the question stops it.
65. Remove the screen lock in the settings of the phone and open the app. It says what happened. Set up a new one, or open
    without a lock: then the switch is off.

## Only on the iPhone

One round with iOS 26. Repeat 66 and 71 with the oldest iPhone there is.

66. With the app ended, open it by each of these: a notice, a button of a notice that opens the app, the widget, a control in
    Control Center, the Live Activity, a `flutterclaw://` link, a file shared to it. Each time the right page opens, once,
    without the page before it flashing up.
67. Give an agent a task of ten minutes with one step that takes six, such as `sleep 360` on a connected machine. Lock the
    iPhone at once. The system shows the work with its progress, and the Live Activity never says that it has to be opened to
    update. The answer arrives as a notice.
68. The same with an agent that hands parts of the work to two others. All of them finish. Repeat it and end the work with the
    button of the system: the chat says that it was stopped, and goes on after a tap.
69. While an agent asks for a permission, answer from the Live Activity on the lock screen and once in the Dynamic Island. The
    iPhone wants to be unlocked before *Allow* counts. The buttons go away at once, also with the app ended.
70. Turn on a Focus. The question of an agent still comes through, with its name and its orb as the sender. A finished answer
    does not.
71. Share to an agent: a selected text from Safari, a page, three photos, a document from the Files app and a contact. Each
    arrives as what it is; text is no file. Afterwards the agent is among the people at the top of the share sheet. A notice
    leads to the app each time, and the sheet says what to do instead when notices are not allowed.
72. Copy the code for a new client on the page *This phone*. A Mac with the same Apple account cannot paste it, and after ten
    minutes the iPhone cannot either.
73. Say "Ask FlutterClaw", and "Ask", the name of an agent and "in FlutterClaw", in the language of the iPhone and with the app
    ended. Rename the agent, open the app once and say the new name.
74. Set a routine for the night, leave the app without ending it, and put the iPhone on its charger with Wi-Fi. In the
    morning it has run once. After an hour or more in the background, compare the use of the battery in the settings: there is
    no entry of note without work.
75. Search for machines in the home network. The system asks for the local network: refuse, and the page says what to do;
    allow it in the settings, and the machine appears. Leave the app for ten minutes, come back and search again. It is
    found again.
76. With VoiceOver on, go through a chat, the tabs and an open menu. The bars of the system are read once, in the order of the
    screen, and nothing behind a sheet or a cover is read.

## Only on Android

77. With the app open and once more with it in Recents, share a text and then a photo from another app to FlutterClaw. Recents
    shows one window of the app, and both arrive in the composer.
78. Choose *While charging* for the agents and leave the app. Connect and disconnect the charger twice: the notice "Your agents
    can be reached" comes and goes each time. It also does after `adb shell am kill ai.flutterclaw.flutterclaw` while the
    phone charges, after a restart, and after an update of the app.
79. Copy an access key in *Settings*. On Android 13 or later the preview of the system shows dots, and the clipboard of the
    keyboard does not keep the key.
80. With `stt.provider` set to `local`, send a voice note of some minutes and write `/stop`. Dictate at once: it works
    without a wait.
81. Edition `full`: let an agent run `kill -9 -1` and `pkill -9 -f flutterclaw`. The first says that it is not permitted.
    The second may end other commands. The app goes on after both.
82. Set the clock of the phone some hours forward, then back, with a routine for the next hour. It runs once and at the right
    time.
