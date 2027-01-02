# Checks on real phones

What neither the tests nor the [simulators and emulators](device-tests.md) prove: the systems of real phones, their cameras,
microphones and networks, other apps, and hours that really pass. Go through the list in this order before a release, with an
iPhone with iOS 26 and an Android phone. Every step says what must happen. The steps for the night come
last, and both phones do them at the same time.

## Both phones

### Permissions and what the phone knows

1. Location, contacts, calendar, camera, microphone: refuse one, allow one, and leave one question with the home gesture. After
   leaving, ask an agent for something else. The next question appears within two minutes. Take one away in the settings of the
   phone: the agent says what is missing.
2. Share only some photos, and on iOS 18 or later only some contacts, then ask for the newest photo and for somebody who is not
   shared. The agent says that it sees only some.
3. Ask "Where am I?" and "What did I do today?", then for the health data of a week, once with the phone locked. The numbers are
   those of the health app of the system, or the agent gives the right reason why there are none.
4. Create, move and delete an all-day event and one with a time. The calendar of the system shows the same, also after a change
   of the time zone.
5. With the phone on silent, set an alarm and a timer as the first thing after installing the app. Both ring under the name they
   were given.

### Camera, sound and speech

6. Let an agent take a picture and a film. Press Stop, go back, leave the app, take a call. The light of the camera goes out each
   time, and pictures are upright. Dictate while an agent wants to film with sound: the film is refused, the dictation goes on.
7. Play music in another app, then talk with an agent and have a long answer read, also with Bluetooth headphones. There is no gap
   between sentences, the orb moves with the words, Stop is silent at once, and the music comes back at the end and after a call.
   Then let an agent play a podcast from the web and lock the phone, on Android once with *Answer all the time* off and once with it
   on. Title, place and controls are there, also on headphones and a watch; it still plays after 20 minutes. Pause for five
   minutes and go on from the lock screen, take a call, have an answer read. After *Stop* nothing is left, and the keys of the headphones
   belong to the other player again. Without *Show what agents say* the lock screen says only FlutterClaw.
8. Settings, *Voice*: play the sample at 1x and 2x with a stopwatch, also with a voice of high quality. 2x takes about half as
   long. *Language you speak* opens within some seconds and has only languages in which dictating works.
9. Send a voice note from Telegram. The agent answers what was said. Settings, *AI account*, *Voice notes*: choose *Only
   this phone* and switch to flight mode once the note has arrived: the same happens, on Android from version 13 on. Send one of
   some minutes, write `/stop` and dictate at once: it works without a wait.
10. On an iPhone, or an Android phone, where offline dictation is missing for the language: with *Only this phone* the agent
    says that it cannot hear, and dictating without a network says that it needs the internet.
    Then turn on *Recognize speech with TinyASR* on the page *Voice* with a network, wait for *Ready* and go to flight mode. Dictate, talk
    with an agent and play it a voice note: all three work, the words appear while you speak, and with the oldest phone they keep up with
    you. Do it with Bluetooth headphones too, and with music that plays: it comes back afterwards. Turn it off in the middle of
    a download, and choose another language: the page offers its download, and the phone listens until then.

### Other apps, web and network

11. Copy a picture, a file and a text selected on a web page, and paste each into a chat: into an empty one with a long press on
    the text field and *Paste*, and with the keys of a keyboard. The first two arrive with a picture and a name, the text as
    text, also if there are pictures in it. The menu offers *Paste* once, and nothing asks or tells before you press it. Then iOS
    asks, but not for the text from the menu. Say no once: the app says that it can’t be pasted, and *Paste* works the next time.
    Then copy three pictures together and say no: iOS asks once, not three times.
12. Let an agent open a page and hand it to you. Sign in and close it. Another agent is signed in there too, and the page has said
    so. Then connect a model provider in the browser tab and take three minutes for it. The app is still there and takes the
    answer.
13. Show the code of an OpenClaw computer as a picture and scan it with the camera app of the phone, with FlutterClaw closed and
    once with it open. The page that connects a machine opens, filled in, and connects nothing by itself.
14. *Connect*, *Advanced*, *Who has access*, *Same Wi-Fi or VPN*, with mobile data on and Wi-Fi off. No address of the mobile
    network is there. Turn on Wi-Fi: its address appears, and a client connects.
15. Look for machines in the home network with two computers that announce themselves. Pull the network cable of one, then look
    again at once. The other one is found within half a minute, with its address. On Android use a phone before version 14, which cannot give up on
    a name.
16. Let an agent read a PDF with text, one with a password, a scan, and one with pages turned to the side. Pictures of pages stand
    upright on white. The text can be read on the iPhone and from Android 15 on. Older ones say when they can only look at the
    pages.

### Notices and the lock of the app

17. Two agents ask something at the same time. Each notice shows the orb of its agent in its own colors.
18. End the app and answer from the lock screen, once without a network. The answer arrives once, on Android also when the network
    comes back later.
19. Settings, *Privacy*: turn the lock on, with *Ask again* at *Every time*. End the app and open it. It asks by itself. Use a
    wrong finger or face until the phone gives up: the code of the phone still opens it. On Android do it also with a phone
    before version 10, where the question is a page of the system.
20. With a sheet open above a chat, go to the app switcher and come back, and record the screen. The switcher shows the symbol and
    no text, and no frame shows the chat before it is unlocked. Then the sheet is there as it was.
21. Attach a photo with the camera, pick a file, answer a question for a permission. None asks again. Tap a link in a chat and
    come back at once: now it asks.
22. While it is locked, share a file to the app and tap a notice. Nothing is shown before it is unlocked, and then the file is in
    the composer. *Don’t allow* and *Stop* in a notice work without unlocking. *Allow* opens the app, asks, and shows the request,
    which is still open. With the app open for more than a minute, make an access key, sign in from a browser on a computer, and
    choose *This is me* for somebody in a messenger. Each asks for the owner, and stopping the question stops it.
23. Remove the screen lock in the settings of the phone and open the app. It says what happened. *Open without a lock* turns the
    switch off.
24. With VoiceOver or TalkBack go through a chat, the tabs, an open menu and the locked page. Everything is read once and in the
    order of the screen, and nothing behind a sheet or the lock is read.

### Data

25. Update from version 1 on a phone that is nearly full. *Start without the old data* works, the page about storage offers the
    old data, and with enough space it comes over.
    With WhatsApp linked in version 1, a message in your chat with yourself is answered after the update without linking
    again, and so is somebody whom version 1 had let in. Then the page about storage no longer counts the old keys.
26. Bring a backup of the system (Google or iCloud) to another phone. The app starts and asks for the accounts again.
27. *Delete everything* while an agent works, on Android with Linux installed. Welcome appears, and the app can be set up again
    without closing it.

## Only the iPhone

Repeat 28 and 29 with the oldest iPhone there is.

Let an agent of version 1 work until its Live Activity is on the lock screen, and update while it is there. It is gone after the
first start. Do it with iOS 16 and with a newer one.

28. With the app ended, open it by each of these: a notice, the widget, a control in Control Center, the Live Activity, a
    `flutterclaw://` link, a file shared to it. The right page opens, once, without another one flashing up before.
29. Share a selected text from Safari, a page, three photos, a document and a contact. Each arrives as what it is, and the agent is
    then among the people at the top of the share sheet. Without the permission for notices the sheet says what to do instead.
30. Share three films of some hundred megabytes together, one of them only in iCloud, and press *Send* at once. A swipe down does
    not close the sheet, *Cancel* does. Send again and go to the home screen as soon as the sheet has closed. All three arrive.
    Repeat it and go to the home screen while it still copies: they arrive, or nothing does, but never a part without a word.
31. Give an agent a task of ten minutes with one step that takes six, such as `sleep 360` on a connected machine, and lock the
    iPhone at once. The system shows the work with its progress, and the Live Activity never says that it has to be opened. The
    answer arrives as a notice. Repeat it and end the work with the button of the system: the chat says that it was stopped, and
    goes on after a tap.
32. Answer a question for a permission from the Live Activity on the lock screen and once in the Dynamic Island, with the app ended.
    The iPhone wants to be unlocked before *Allow* counts, and the buttons go away at once.
33. Turn on a Focus. The question of an agent still comes through, a finished answer does not.
34. Choose the Buddhist calendar under Settings, General, Language & Region, then let an agent create a reminder. The date is right
    in the reminders app.
35. With *Only this phone* for voice notes, before the first dictation, the agent says that it cannot hear, and no question
    of the system appears.
36. With VoiceOver on, an answer is read with the voice and the speed chosen in the app. A personal voice is not in the list.
37. Copy the code for a new client under *Connect*, *Advanced*, *Who has access*. A Mac with the same Apple account cannot paste it, and after ten
    minutes the iPhone cannot either.
38. Say "Ask FlutterClaw", and "Ask", the name of an agent and "in FlutterClaw", with the app ended. Rename the agent, open the app
    once and say the new name. With the lock on, Siri says that the app is locked.
39. Look for machines. The system asks for the local network: refuse, and the page says what to do. Allow it in the settings, and
    the machine appears.
40. Let an agent open `http://neverssl.com` in its browser. The page appears.
41. Leave the app while the alert before a chat is deleted is open, with the lock on. On the way back it is gone and nothing was
    deleted.

42. Have an agent open a page that shows the name of the browser, such as `https://www.whatismybrowser.com`. It says Chrome on
    Android and Safari on an iPhone, and no web view. Ask for the page as a computer sees it: it changes and the tab stays.
43. Have an agent click on a link that opens a window, and on a button that opens one with a script. Both open as a tab. Let
    it close the first tab and go on in the second.
44. Sign in on a site through `browser_ask_user`. Close the app and open it again: every agent of the phone is still signed in
    there. Let one save the sign-in under a name, then read the cookies of the site: the card names it, and the answer has those
    hidden from scripts too. Delete them, open the page again: you are signed out. Load the name and open the page again: you are
    signed in, also on a site that keeps its sign-in in `localStorage`. Let it save an invoice from there (`browser_download`): the
    card has its address, and the file is no page for signing in. Do it on Android and on an iPhone. Choose *Sign out of all
    websites* under *Privacy*: you are signed out, and the name is gone.
45. Run a script on a page, and one on each page that opens. Both cards show the whole script. After *Always* neither is asked
    about on this site, and on another one it is.
46. Turn off pictures for a tab and open a page with many: none appears, and the text does. Tell a map a place: it shows it, and
    the phone asks for no permission.

These are about Linux on an iPhone, with the oldest one there is and with a new one:

- Install it under *Connect*, *Advanced*, *Linux*, once with the app in front and once leaving the app as soon as the first percents show. The
  second time it goes on behind other apps, or when the app is opened again, and ends with *Alpine* and its version.
- Let an agent write a Python script and run it, install a program with `apk add`, and work with a file of its workspace. The
  files page shows what the command wrote.
- Let an agent start `sleep 600` in the background and go to the home screen for ten minutes. The app is not ended by iOS, and the
  next command works.
- Open a camera and a large game while a command runs. The app may be ended, but Linux still starts afterwards.
- Update from version 1 with something in its Linux. **Settings**, **Storage and backup**, **Moved from version 1** says that Linux
  has to be installed again. After that `ls ~/flutterclaw-1` shows the old files.
- Look at *Battery* in the settings after a day on which nobody used Linux. Nothing of it shows.

## Only Android

47. Open the camera, the photo picker, the file chooser and the share sheet, each from an agent and from the chat, with "Don't keep
    activities" switched on in the developer options. Each gives its answer. Open the camera from the composer, end the app with
    `adb shell am kill ai.flutterclaw.flutterclaw`, and confirm the picture. The app starts again with it in the composer.
48. With the app in Recents, share a text and then a photo to it. Recents shows one window, and both arrive in the composer.
    Share a table (CSV), a contact and a date of the calendar: FlutterClaw is among the apps each time, and its agents are too.
49. While agents cannot use other apps yet, ask one for something in another app: the page **Use other apps** opens, and its button leads to
    the settings of the phone. Turn it on there. Then let an agent do something in two other apps. One card names both. Set the phone to switch the
    screen off after 15 seconds: it stays on until the agent is done. Touch the screen: the bar says
    that the agent waits, and it goes on after 10 seconds, or with *Continue* when you went to
    another app. Press *Stop*, and another time switch the screen off. Both end it at once. Let it
    open the settings of FlutterClaw and the page for the lock of the phone. Both are refused. Let it open a bank app, a
    password manager, the store, Termux and the page for accessibility: each asks with what can happen there, and only on the phone, also
    when you wrote from Telegram. Allow the store and let it install and remove an app: it asks each time. Give a permission
    to another app: it asks. Try the same for FlutterClaw: refused. Write it a password for a test page and let it type
    it: the card does not show it, nor does the notification. Open the last apps: their pictures are black. Let it change the ringtone in the settings and read the notifications: both work. Do this
    on phones of two makers and in two languages, and look at the pages for special access, VPN and
    device administrators. Let a question for a permission appear while it works: the agent touches nothing
    and looks again. Then have it ask for something else, such as a message to somebody. The bar
    asks, with large text in the settings of the phone too, and *Open FlutterClaw* leads to the
    chat. Ask for the same from Telegram: with the calculator in front the answer from there counts,
    with Telegram in front only its buttons, and with Chrome in front only the bar and the app.
    Install the app from a file and turn screen control on: it leads past "restricted setting".
    Have it write in a chat app, a browser and a note, find something far down in a long list, move an
    icon, zoom a map, and work in an app that draws everything itself, such as a game: it gets a
    picture with numbers there. Watch that it does several steps in a row, and take the phone in
    between. Have it write to somebody in WhatsApp: the card says to whom and what, and with *Always* only
    that person is not asked about again. Let it go to the last step of an order: it asks before the
    button. On a divided screen it sees only the app you allowed. Send yourself a code while it takes a
    picture: the message and the keyboard are black in what it gets. Let it open a link to another chat in an app
    that is open already: it reads the new page.
    Then under **Use other apps** use *Try it*. Set the phone to be reachable all the time (**Wake the screen** is on by itself), take its lock away
    and let it lie until the screen is off. A message from Telegram and a routine with a named app both wake it.
    With a PIN it stays locked, and the agent says why. A routine that opens another app is refused.
50. Without the screen control ask an agent to open another app and the pages of the settings for Wi-Fi, sound and battery. They
    open. Ask what the clock app can be started with, and have it start a timer of a minute with a label: the card names the app and
    every value. Share a text without naming an app: the system asks you which one, and FlutterClaw is not among them. Ask for a
    bank app. It asks first, only on the phone. Then turn on **Open apps at any time** under **Use other apps**, leave the app and ask from a
    messenger: the app and a web page open above what you are doing. Turn it off again: the agent says that it needs you.
51. Ask for a picture of a page with a card number typed in. It shows dots. Copy an access key in the settings of the app: from
    Android 13 on the preview of the system shows dots, and the clipboard of the keyboard does not keep the key.
52. Turn all speech engines off in the settings of the phone, then have something read. The app says that it cannot. Choose a voice
    that needs the network and go offline. It says why it does not read.
53. With an agent, an account and a messenger, and nothing chosen at *Answer all the time* on the page *Server*, on phones with Android 12,
    14, 15 and 16: restart the phone and unlock it without opening the app. The notice "FlutterClaw is running" appears and the
    messenger is answered. The same after an update of the app, after `adb shell am kill ai.flutterclaw.flutterclaw`, and after
    many large apps were opened one after the other. Talk to an agent, press *Stop* in the notice, then connect the charger, wait for a routine and restart
    the phone: it stays off until the app is opened. Press *Stop* once more with the app open: *Server* says that it is not
    running, and *Start now* starts it. Do the same with *Only while charging*.
54. Choose *Only while charging* and leave the app. Connect and disconnect the charger twice. The notice comes and goes each time,
    also after a restart and after an update of the app.
55. Let an agent run `pkill -9 -f flutterclaw` in Linux. It may end other commands, and the app goes on.
56. Install the app anew and set it up. The last step of the first start has *Run in the background*: a tap shows the question
    of the system. Go on once with it allowed and once without. Neither time does the app ask again when the first chat is there or after
    the next start, and *Battery use* on *Server* leads to the same question. Without it, *Connect* says under *Needs you* that
    Android slows the app down.
57. Turn the phone off for an hour, then on, and unlock it. A notice says from when to when the agents were off, because the phone
    was off, and *Server* says it too. Restart it right after that: there is no other notice.
58. Take the key of the Telegram bot back in Telegram while the app is not on the screen. A notice says that Telegram doesn’t work,
    once, also after a restart. It goes when a new key works. Remove the phone from the linked devices of WhatsApp: one
    notice says that it is not linked any more and opens the page with *Link again*.
59. On a Xiaomi and a Samsung phone with its usual settings for the battery, not exempt: do 53. Write down what does not come back,
    because these makers have limits of their own.

- Install version 1, switch its accessibility service on, start an agent and update. The page for accessibility lists FlutterClaw once
  and on, **Use other apps** says "Agents can use other apps", and an agent opens the clock and taps in it, before anybody
  has touched a switch. Do it once with an app from a file on Android 13 or later: no "restricted setting" appears. Restart the phone: it is
  still on. Repeat it from version 2.0.0 with the service switched on there.
- After an update from version 1, the page for the notifications of FlutterClaw lists no channel twice.
- Update from version 1 with something in its Linux. **Settings**, **Storage and backup**, **Moved from version 1** says that Linux
  has to be installed again.

## With real accounts and computers

60. WhatsApp, Telegram, Signal, Discord and Slack, each with an account of its own: connect it by its guide, let in a second person, chat,
    send a picture both ways, answer a question for a permission there, and turn the network off for a minute while somebody
    writes. Every message is answered once.
    With WhatsApp, use a number that you can lose, and also: write from a second linked device, write in a group of ten or more,
    send and get a voice note, a picture and a document, and let the app rest over night while people write. The tests know its
    protocol only from the same sources as the app, so this is the only check against the real one.
    Then link it with *My own number*. A friend who is not added writes: they get no answer and no blue
    ticks, no question arrives, and the message stays unread on the main phone. Add them: the next message is answered with the
    name of the agent above it. Add a group from the list and mention the number there. Ask the agent to write to somebody who is not
    added, and to a number that has no WhatsApp: a card names both, and the second one ends with the reason.
    With a mobile number of Argentina, Mexico or Brazil, add the person and write to them with and without the digit that
    marks it (`+54 9 11 …` and `+54 11 …`): both reach them, and they are answered.
61. Search the web with Brave and with Tavily. Have pictures made by OpenAI, Gemini, OpenRouter and xAI, by xAI also from two
    pictures of yours. Have a voice note written down by each account that can.
62. Connect Hermes Desktop and a client of OpenClaw to the phone, chat, answer a question for a permission and stop an answer. Then
    lock the phone in the middle of an answer. With *Answer all the time* the computer goes on. Turn that off on the
    iPhone: when iOS stops the app, the computer says that the connection is gone, and has everything once the app is open again. Repeat it with mobile data over
    a VPN.
63. Do the first part of 62 with the official phone apps of Hermes and OpenClaw on another phone. Nobody has tried them yet.

Email, with an account at Gmail, at iCloud and at a service that no table knows. The tests know them only from their
documentation:

- Add each on the page *Email*. A wrong password says so, and the page for a password for apps opens at the right place.
- Let the agent look for an email, read one with a file, answer it, mark it and move it to the trash. The answer stands
  below the email it answers, and once in *Sent*.
- Make a routine for an email from a certain person. It runs at the next look after that email came, and for no other.

## Routines that wait for something

These need a phone that moves, and nobody has tried them yet.

- Make a routine for arriving at a place 500 m away and one for leaving where you are. The phone asks for the location at
  all times when you save, on Android with the page of the system. Close the app from its switcher, not with *Force stop*,
  and walk. Both run within some minutes, once each.
- Restart the phone in between and walk again: the places are still watched.
- Take the permission back in the settings of the system. The page of the routine says so and offers to allow it.
- Make one for the charger. With the app open it runs when the cable goes in. With the app closed it runs when the app is
  opened while the phone still charges.
- Make one for a program, and call it with `curl` from a computer.

## The night

64. Android, *Answer all the time*: let a routine run every hour with the phone lying still. It is late by what
    [energy.md](architecture/energy.md) says, and never missing.
65. iPhone: set a routine for the night, leave the app without ending it, and put the iPhone on its charger with Wi-Fi. In the
    morning it has run once.
66. Then restart the iPhone and leave it locked until a messenger or a routine would have woken the app. After unlocking, all
    settings and accounts are as before.
67. Look at the use of the battery in the settings of both phones after some hours without work. The app has no entry of note.
68. Android, all night with the phone lying still and Telegram, Discord and WhatsApp connected: write to each from another phone in
    the evening, at some hour of the night and before anybody touches the phone. Do it four times: with and without the exception
    from battery optimization, on a charger and not. On the charger, and with the exception, answers come within a
    minute. Otherwise they come within a quarter of an hour, or an hour in deep sleep, and no message is lost.
69. Repeat the night on battery with *When the screen is off* on the page *Server* at *Save battery* and at *Always at once*, and write down what
    the battery lost each time.

## An iPhone behind other apps

Nobody has tried these on an iPhone yet. Set up an account and Telegram or WhatsApp, and touch nothing on the page *Server*.

- Go to the home screen: the lock screen shows the agent and the next routine, without a button. Lock the iPhone, wait
  ten minutes and write from another phone: the answer comes within some seconds. The same after a night, on battery and on a
  charger. Write down what the battery lost.
- Play music in another app before and after leaving FlutterClaw. It goes on, just as loud, and its controls stay.
- Take a telephone call of some seconds and one of five minutes, and ask Siri something. Each time messages are answered again
  within a minute after the end, without opening the app.
- Connect and take away headphones and a loudspeaker over Bluetooth while the iPhone is locked. Messages are answered after that.
- Hold a live call with an agent, let one play music, and have an answer read aloud, each with the iPhone locked. The sound is
  as it should be, and messages are answered afterwards.
- Turn on Low Power Mode: messages are still answered.
- Turn off that the agents answer all the time, in the app: the lock screen shows nothing any more.
- Swipe the app away: the Live Activity is gone within some seconds. Restart the iPhone: nothing is answered. Open the app once and
  leave it: messages are answered again.
- Open an app that needs much memory, such as a game, and write down whether iOS ends FlutterClaw.
- *Only while charging*: with the cable in, open the app once and leave it. It answers until the cable is pulled out.
- Connect a computer in the same Wi-Fi, lock the iPhone and chat from the computer.

## Server mode

70. iPhone on its charger, with Telegram connected: open *Server mode* on the page *Server* and leave it for a night. After
    about 20 seconds the screen is almost dark and still readable up close, the clock moves a little each minute, and a
    message is answered within a minute at any hour. In the morning the battery is full and the iPhone is not hot.
71. In server mode pull down Control Center, take a call, and open another app. Each time the brightness is the one you had,
    and it goes down again after coming back. Close server mode: brightness and Auto-Lock are as before. End the app from
    the app switcher while the screen is dim, and write down which brightness stays.
72. Unplug: the page says so, and the screen locks after the time of Auto-Lock. Plug in again: it stays on. Unplug and choose
    *Stay on with the battery*: it stays on.
73. Turn the Wi-Fi off for ten minutes: the page says that there is no network. Turn it on again: the messengers connect by
    themselves and answer what was written meanwhile. Do the same by restarting the router.
74. Ask in Telegram for something that takes some seconds, and go to the home screen at once: the answer still arrives. Ask
    for something that takes minutes and do the same: it arrives once, after the app is opened again.
75. Set Guided Access up as *Before you leave it* says, and check that every name there is the one in the settings. Leave it
    for a night. Repeat 70 and this on an iPad, whose screen may give more light and heat.
76. Android: *Dim the screen*. The screen goes dim after 20 seconds, has its usual brightness in other apps, and after
    *Close* turns off by itself again.

## Live calls

77. Talk with an agent that uses a Google Gemini account, at the loudspeaker, with wired and with Bluetooth headphones. It does not hear
    itself, stops within a moment when you speak, and *Tap to interrupt* is silent at once. Ask for something that needs a
    permission: it says that it needs you, "yes" does nothing, and the card does. The chat has every sentence afterwards, once.
78. Lock the phone during a live call and go on talking for five minutes, with a task that uses a tool, on both platforms. Then with the lock
    of the app on: behind the lock screen the call goes on, in front of the locked app nobody hears or speaks. The first call of all,
    in which the microphone is asked for, does the same.
79. During a live call take a telephone call, pull out the headphones, switch from Wi-Fi to mobile data, and mute for three minutes. The first
    two pause the call and a tap goes on; the others do not end it. After *End* the light of the microphone is off and the
    notice of the service is gone.
80. Talk for longer than fifteen minutes. The call goes on without repeating anything.
81. Make a call small with the arrow and with the back gesture, on an iPhone with a Dynamic Island, on an iPad and on Android with two
    columns. The strip covers neither the island nor a button, stays while pages, sheets and the keyboard come and go, and does not
    jump when the bars of iOS 26 change. Speak: the words grow in the chat and are there once. Write a flight number: the
    agent takes it up. Take a photo and choose one from the composer: the call goes on. With a screen reader the
    strip is read first and does not talk into the conversation.
82. The same without a live call, by dictation and reading aloud: what you write is answered aloud.
83. *Voice*, *Send what I dictate*: dictate with pauses of two and of four seconds, on both platforms. Only the second one sends. With
    the switch off, none does.

## Work above other apps

84. Android, with *Display over other apps* allowed and the accessibility service off: give an agent a task of some minutes and go to
    another app. After four seconds the pill is at the edge, its steps change, and what lies beside it can be touched and typed
    into. Drag it down and to the other side, tap it (the chat opens), go back, swipe it away. The next task has one again, where it
    was dragged to. At the end there is a tick.
85. The same with only the accessibility service on. Lock the phone meanwhile, with a code and with a swipe: nothing is above the
    lock screen, and the pill is back after unlocking. Take a call, turn the phone, unfold it, change to dark and to the largest letters.
86. Let an agent use another app: the pill is gone while the bar is there. Let it ask something that has to be written. Touch the
    field: the keyboard comes and does not cover it, also when the bar was at the bottom. Send the answer; the agent goes on and
    the app has the keyboard again. Once more, and put the keyboard away with *Back* instead.
87. TalkBack: the pill is one element with the step, a double tap opens the chat, and its menu has *Hide for this task* and *Move to
    the other side*.
88. The permanent notification has the orb and the name of the agent and the next routine with its time. Open it up: *Ask* opens a new
    chat, *Talk* a conversation, also from the lock screen. Look at it light, dark, with the largest letters, and on a phone that
    hides private things on the lock screen: there it does not name the routine. Swipe it away: messages are still answered, and it is
    not back after ten minutes, after a routine, and after the app was opened and left.

## The AI of the phone

89. An iPhone with Apple Intelligence turned off: under **Models on this phone**, or under **On this phone** where nothing can be
    downloaded, the app says where to turn it on. Do it and come back: the page has **Use
    Apple Intelligence** without a tap. Ask something, then “remind me tomorrow at 9”: the card for the permission comes, and the reminder is there.
90. A long chat with it, 30 messages: it goes on and is summarized. In airplane mode it still answers.
91. A phone with Gemini Nano that has not downloaded it: **Download** shows how far it is, also after leaving the page and coming
    back. Then ask something, in English and in another language, and stop an answer in the middle.
92. Android, with it as the only model: a routine that runs while the app is closed says that this AI needs the app on the screen.
93. A phone without either: nothing about it is anywhere.
94. An iPhone with 12 GB: under **Models on this phone**, download Qwen3.5 4B. Leave the app in the middle and come back, turn on airplane
    mode for a moment, stop it and go on: it never begins again from nothing.
95. With each of the three models: **Measure the speed** twice, the second time without loading. Then “remind me tomorrow at 9 to call Ana”, “what do I
    have on Saturday?” and a question that needs the web, in the language of the phone. The right tool is used, with the right day.
96. During a long answer, go to the home screen and come back: the app is still there, and the chat says why the answer ended. Open the
    camera and a large game, then ask again: the model is loaded again.
97. An iPhone with 12 GB, Gemma 4 E2B: go on with one chat until it is summarized. The app is not closed by iOS for
    its memory, and the wait for the first word at the end is bearable. Note it.
98. With Gemma 4 E2B: send a photo from the camera, held upright, and one from the library, and ask what is on them; then ask
    one more question about the first. It answers about what is there, and iOS does not close the app for its memory.
99. Android with 8 GB or more: Qwen3.5 2B answers, also a message from a messenger while the app is closed.
100. Delete a model that an agent uses: the storage of the phone is back, and the agent says that the model is not there.
