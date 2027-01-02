# Releases

At the end, a version of FlutterClaw is on GitHub, on Google Play and on the App Store.

## Language

Commits, pull requests, release notes, the changelog and the "What's new" of the stores are in English. Where a
store wants another language, translate the English text.

## What you need

- Flutter in the version of `.flutter-version`, JDK 21 and the Android SDK.
- For iOS a Mac with Xcode 26 or later, and an account in the Apple Developer Program.
- An account in the Play Console. A personal one that is newer than November 2023 may publish only after a closed test with 12
  people for 14 days.
- **The key of version 1**, see step 4. Look for it first.

## 1. Set the version

`pubspec.yaml` is the only place:

```yaml
version: 2.0.0+21
```

Before the `+` is the version people see. After it is the build number, which must grow with every upload, also
across versions. Version 1 ended at `1.0.19+20`.

## 2. Write the changelog

`CHANGELOG.md` holds the notes of the release you prepare. Compare with the last tag and rewrite it.

```sh
git fetch --tags
git log <last tag>..HEAD --oneline --no-merges
```

Group what people notice: new, changed, fixed. Leave out the rest. Links have to be whole addresses, because GitHub shows this
text on another page.

## 3. Check

```sh
flutter pub get
dart run tool/check_packages.dart     # format, analyze and test every package
flutter analyze
flutter test
dart run tool/words.dart --check      # texts; tells which translations are missing or old
dart run tool/reference.dart --check  # tables in docs/
scripts/ci/sandbox-conformance.sh     # Linux on x86_64 only
```

CI also builds the Android app, runs the iOS tests on a Mac, and builds the release for the iPhone with the newest Xcode that GitHub
has. The workflow `devices` walks through the app on simulators and
emulators; look at the pictures of its last run, see [device-tests.md](device-tests.md). What only real phones prove is in
[device-checks.md](device-checks.md).

On a branch CI leaves out the slow jobs for one platform when nothing changes that they are about: the tests on a Mac, the release for the
iPhone, the Kotlin tests and the machine for Linux (`scripts/ci/plan.py`). On `master` it runs everything that has not passed for the same
commit yet. So wait for `master` to be green before a release, and not only for a branch. The pictures of all languages are taken on
`master`; for a branch, start the workflow `languages` by hand.

The rules of time zones come with the package `timezone`. Update it with
`flutter pub upgrade timezone` when its changelog names a newer IANA release, and change `bundledZones` in
`packages/fc_runtime/lib/src/kernel/zones.dart`; a test compares the two.

## Without a computer of yours

The workflow [`stores`](../.github/workflows/stores.yml) does steps 4 to 6 on GitHub and hands the app to the testers. Push a tag, and it
builds what is in `pubspec.yaml` there:

```sh
git tag v2.0.0-beta.1
git push origin v2.0.0-beta.1
```

When both apps are built, GitHub writes to you and waits. Open the run, **Review deployments**, choose `stores`, **Approve and deploy**. Then
it signs and sends:

| Where | What happens |
|---|---|
| TestFlight | The build goes to all groups of testers. Those from outside get it after Apple has reviewed it |
| Google Play | The App Bundle goes to every test that is running. If Google refuses that, because a form about a new permission is missing, it stays in the Play Console as a draft: open it, fill in the form and start it there. Without a key for Google, you upload the App Bundle there yourself: it is in `android`, under **Artifacts** on the page of the run |
| GitHub | A release with the APK, the notes from `CHANGELOG.md` and the source of Linux. A tag with a hyphen makes a beta, which does not become "Latest" |

The page of the run says what is left for you. Nothing goes to production or to the App Store. What testers read is in
[what-to-test.txt](what-to-test.txt).

When a part fails, or the iPhone is *cancelled* because GitHub had no Mac free, use **Re-run failed jobs**: what is done stays done. A second
try takes the same commit. So when something has to change, because the number is taken or Apple refuses the build after the upload, raise the
build number, commit, and push a new tag such as `v2.0.0-beta.2`.

A push to a branch that changes something about this is a rehearsal. It builds the same, signs Android with a key made for the moment, and
sends nothing.

### What it needs once

1. **A key of App Store Connect:** [Users and Access → Integrations → App Store Connect API → Team
   Keys](https://appstoreconnect.apple.com/access/integrations/api), with the role *Admin*, which signing without a certificate needs. The file
   can be downloaded only once. The *Issuer ID* is above the list.
2. **The identifiers of step 4, with all that the table there lists.** When Xcode has signed this version once with your account, they are
   complete. A key cannot turn on the group and the two kinds of notifications. To do it by hand, open
   [Identifiers](https://developer.apple.com/account/resources/identifiers/list), make the one that is missing with **+**, tick what the
   table says, and choose `group.ai.flutterclaw` with **App Groups → Configure**.
3. **The secrets.** This takes the key of step 4 from the clone that has it, and shows nothing of it:

   ```sh
   scripts/store-secrets.sh ~/Downloads/AuthKey_ABCDE12345.p8
   ```

They lie in **Settings → Environments → stores**. Only a tag `v*` reaches them, and only after you agree, so neither another workflow nor
somebody who can only push gets at them.

| Secret | What it is |
|---|---|
| `ANDROID_KEYSTORE_BASE64`, `ANDROID_STORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` | The key of step 4, and what `android/key.properties` says about it |
| `ASC_KEY_P8`, `ASC_KEY_ID`, `ASC_ISSUER_ID` | The key of App Store Connect |
| `PLAY_SERVICE_ACCOUNT_JSON` | The key of a service account for Google Play. It can come later |

Two **variables** of the repository say what the app is called at [Dropbox and GitHub](#registering-the-app-at-other-services). Without them
the run warns, and the app goes out without Dropbox and with a key for GitHub. When they are there, say so in `CHANGELOG.md`.

**For Google Play** ([Google](https://developers.google.com/android-publisher/getting_started)): in a project of Google Cloud that no other
developer account uses, enable the *Google Play Android Developer API*, create a service account, and a JSON key for it. Then in the Play
Console, **Users and permissions → Invite new users**, enter the address of the account and give it for this app *View app information* and
*Release apps to testing tracks*. Hand the file to the same script. Until the key works, which can take a day, the part for Android stops
before it signs anything.

## 4. Sign

**Android.** Use the key of version 1. Android updates an app only when both have the same key: with another one, everybody would
have to remove the app first, and with it all their agents and chats. The certificate of the releases since 1.0.8 has this
SHA-256, and `build-release.sh` stops when yours has another:

```text
175fac6a5c90659f9c44497699cb98d8124035dbd7ddc82c3c2a7669cb94b8b1
```

The APKs up to 1.0.7 had the debug key of Android, so whoever still has one of them cannot update it.

Keep the key and its password in two safe places. Write `android/key.properties`, which git ignores.

```properties
storeFile=<absolute path of the keystore>
storePassword=<your password>
keyAlias=<name of the key in it>
keyPassword=<your password>
```

**iOS.** You need a Mac with a current Xcode and an Apple Developer account. Write your team into
`ios/Flutter/Signing.xcconfig`, which git ignores:

```text
DEVELOPMENT_TEAM = <your team id>
```

All plugins are Swift packages, and CocoaPods is not used. A plugin without a `Package.swift` cannot be added. That is why
`flutter_inappwebview` is a beta: its last stable version has none. Take the first stable one that does. If you
archive in Xcode instead of with the script, start Xcode from a terminal with
`BYPASS_PERMISSION_LOCATION_ALWAYS=1 open -a Xcode ios/Runner.xcworkspace` and check the result with
`scripts/ci/check-ios-app.sh`. The variable leaves out what a plugin would ask for. The app itself asks for the location
"always" only when a routine waits for a place, and the check makes sure that it says why.

Xcode makes the profiles by itself when you are signed in. Three identifiers belong together, and all use the group
`group.ai.flutterclaw`:

| Identifier | What it needs beside the group |
|---|---|
| `ai.flutterclaw.flutterclaw` | HealthKit, Communication Notifications, Time Sensitive Notifications, Increased Memory Limit, Extended Virtual Addressing |
| `ai.flutterclaw.flutterclaw.Share` | nothing |
| `ai.flutterclaw.flutterclaw.FlutterClawWidgets` | nothing |

## 5. Build

```sh
scripts/build-release.sh            # all platforms this computer can build
scripts/build-release.sh android    # or ios
scripts/build-release.sh --bump     # raises the build number first
```

The files are in `build/release/`.

| File | For |
|---|---|
| `flutterclaw-<version>-<build>.aab` | Google Play |
| `flutterclaw-<version>-<build>.apk` | GitHub |
| `flutterclaw-<version>-<build>.ipa` | App Store Connect |

Without `android/key.properties` the script stops. `--debug-signing` builds anyway, for tests only, and marks the
files `debug-signed`. When Xcode cannot sign the app for the iPhone, the script stops too; the reason stands above, below “Encountered
error while creating the IPA”. The build number counts for both stores, so look for the highest one in both before you raise it.

To try a release beside the app that is installed, without touching its data:

```bash
ORG_GRADLE_PROJECT_allowDebugSigning=true ORG_GRADLE_PROJECT_beside=true flutter build apk --release --target-platform android-arm64
```

It is called "FlutterClaw Test" and has an id of its own. Link WhatsApp in only one of the two: both would answer.

### The app for Android

Google Play and GitHub get the same app, with the id `ai.flutterclaw.flutterclaw`. It needs Android 8 or later.

A phone can change from one to the other, and from version 1 to this one, only if both carry the same signature. With Play App
Signing, that means giving Google your own app signing key. The Play Console shows the certificate it uses under **App signing**:
compare it with the one in step 4.

The programs of the Linux sandbox have to lie on the phone as files. `useLegacyPackaging` in `android/app/build.gradle.kts` says so to
the APK, and to the App Bundle for the APKs that Google Play makes from it.

F-Droid itself does not take the app: the code that reads QR codes is not free software (ML Kit of Google), and the programs of the
sandbox were built before.

Android will ask for a developer whose identity is known also for apps that do not come from a store, country by country since
September 2026. Register the package name and the key in the
Play Console (or in the [Android Developer Console](https://developer.android.com/developer-verification)), or phones in those
countries will refuse the APK.

`scripts/ci/check-apk.sh <apk>` fails when an APK lacks the service or the permission of an ability or a program of the sandbox, or
grew too large. It runs on Linux.

## 6. Publish on GitHub

First bring the work to `master`: the app and the stores show the privacy policy from there.

```sh
git tag v2.0.0
git push origin v2.0.0
awk '/^## /{n++; next} n==1' CHANGELOG.md > build/notes.md    # only the newest version
gh release create v2.0.0 --title "v2.0.0" --notes-file build/notes.md build/release/flutterclaw-2.0.0-21.apk
```

Add `--draft` to look at it first, and the archive of the Linux source, see step 7.

A **beta** gets a tag such as `v2.0.0-beta.1` and `--prerelease`, so that the last finished version stays the newest one. The stores
know no such names: there the version stays `2.0.0`, and only the build number grows.

## 7. The Linux sandbox

It has two parts on Android and two on iOS.

**TinyASR** turns speech into text inside the app. Its libraries are in the repository, under
`packages/fc_native/android/src/main/jniLibs` and `packages/fc_native/ios/fc_native/TinyAsr.xcframework`. Its models are not: the app
downloads them, and `lib/device/speech/tinyasr/packs.dart` pins their revision and checksums. To build the libraries again, on
Linux or a Mac with rustup and the NDK, and to hear a recording with the result:

```bash
scripts/build-tinyasr.sh
```

`packages/fc_native/test/real_ear_test.dart` says how.

**PRoot** runs the Linux programs on Android. Its binaries are in the repository, under `android/app/src/main/jniLibs`. To
build them again:

```sh
scripts/build-proot.sh
```

The script takes [termux/proot](https://github.com/termux/proot) at the commit that it names, unchanged, and writes
to that folder. It needs `git`, `make`, `curl`, `shasum` and the Android NDK. It finds the NDK of the app in the
Android SDK; set `ANDROID_NDK_HOME` if it is somewhere else. On Linux the result is byte for byte what is in the
repository, so `git status` shows no difference. On a Mac this has not been tried.

To move to a newer PRoot, change the commit in the script, build, and run `scripts/ci/sandbox-conformance.sh`. Do
not go back behind `60df4f2a`: older ones let a failed hard link move files of the app.

**The machine** runs them on an iPhone or iPad. Its engine is compiled with the app from C
(`packages/fc_native/ios/fc_native/Sources/FcVm`). The kernel and the program that starts everything in it lie in
`packages/fc_native/ios/fc_native/Sources/fc_native/Machine`; build them again with `tool/iphone_linux/build.sh`, which names
the version of Linux and its checksum. Change the version in `assets/licenses/iphone-linux.txt` with it: the license of Linux
wants everybody who gets the app to find the source it was built from. Attach the archive of the source to the release on
GitHub too, so that this does not depend on kernel.org.

**The root file system** is not in the app. The phone downloads the Alpine minimal root file system from
`dl-cdn.alpinelinux.org` when the sandbox is first installed, and checks its SHA-256. To move to a newer Alpine,
change the version, sizes and checksums in
`packages/fc_native/android/src/main/kotlin/ai/flutterclaw/fc_native/sandbox/SystemImage.kt` and in
`packages/fc_native/ios/fc_native/Sources/fc_native/Sandbox/SystemImage.swift`.

## 8. The stores

Store rules change. Read the current pages before you submit. The texts, the pictures and the answers for the forms about privacy
and age are in [store-listing.md](store-listing.md).

- **Google Play:** Play Console → **Test and release → Internal testing → Create new release**, and upload the `.aab`. Install it from
  there over version 1, look whether everything moved in, and only then promote it: to the closed or open test, and later to
  production, first for a part of the users.
  - A release with a permission that Google has not approved yet can only be started in the console, also for a test. The programming
    interface [refuses it](https://support.google.com/googleplay/android-developer/answer/9214102) and takes only a draft.
  - Fill in **Policy and programs → App content** first. While a declaration is missing, no change to the app goes out.
  - The internal test is there within minutes and is not reviewed before. The other tests are, and with a declaration that can take
    weeks. Do not replace a release that waits. Whoever joined the internal test does not get the versions of the others.
- **App Store:** upload the `.ipa` with [Transporter](https://apps.apple.com/app/transporter/id1450874784), or the archive in
  `build/ios/archive` with the account of Xcode (*Organizer → Distribute App → App Store Connect*). *TestFlight Internal Only* there
  makes a build that can never go to others. After some minutes it is
  in App Store Connect under **TestFlight**. Install it from there over version 1, then choose the build in the version you submit,
  with a phased release.
  - Testers from outside get a build after a review. It wants the page **Test Information**: a description, an address for feedback, a
    contact, and [notes for the reviewers](store-listing.md#notes-for-the-reviewers) with a key to try the app.
  China asks for a permit of its own for services with an AI, and Apple once refused the app for offering companies
  that have none there (guideline 5). The app does not offer them on a phone whose region is China mainland or whose App
  Store account is Chinese; [models.md](models.md#in-mainland-china) lists them. Check it before you submit:
  - On a phone without any account, set the first language to 简体中文 and the region to China mainland. The first
    start, **Settings → AI account** and **Connect an account** name none of those companies, **Settings → Voice** has no
    live calls, and a search of the settings for “claude” finds nothing.
  - On an iPhone with a sandbox account of the Chinese App Store the same is true whatever the language. Only a real
    phone shows this.
  - With an account that was connected before, that account is still there and answers.

The icons are drawn by `python3 scripts/make-icons.py` from `assets/logo.png`: a light, a dark and a tinted one for iOS, two layers
for Android. On a Mac with Xcode 26 or later you can go one step further and make a layered icon in Icon Composer from the same
picture, so that Liquid Glass can work with it.

### Google Play

The Play Console finds the permissions in the App Bundle and shows a form for some of them under **Policy and programs → App content**.
"Before" says whether version 1 had the permission in its manifest. Look at what was answered then, and change it where it is not
true any more. As long as version 1 is on a track, leave what was answered only for it: `FOREGROUND_SERVICE_DATA_SYNC`,
`FOREGROUND_SERVICE_REMOTE_MESSAGING` and writing steps.

| Permission or service | Before | What Play shows |
|---|---|---|
| Accessibility service (`FlutterClawAccessibilityService`, and `ScreenService` for phones where it was switched on in 2.0.0) | yes | A declaration with a video |
| `QUERY_ALL_PACKAGES` | yes | A declaration |
| `ACCESS_BACKGROUND_LOCATION` | yes | A declaration with a video |
| `READ_MEDIA_IMAGES`, `READ_MEDIA_VISUAL_USER_SELECTED` | new | A declaration for photos and videos |
| `FOREGROUND_SERVICE_CONNECTED_DEVICE` | new, before `DATA_SYNC` and `REMOTE_MESSAGING` | A declaration with a video |
| `FOREGROUND_SERVICE_MICROPHONE` | new | The same |
| `FOREGROUND_SERVICE_MEDIA_PLAYBACK` | new | The same |
| Health Connect: steps, heart rate, sleep, all energy | yes | The declaration for health apps, with a reason for each type |
| Health Connect: distance, exercise, resting heart rate, active energy, oxygen, weight | new | The same. Version 1 also asked for writing steps, which this one does not |
| Contacts | yes | A declaration, once the app is built for Android 17 (`targetSdk` 37). Exact location gets one too |
| `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`, `SYSTEM_ALERT_WINDOW` | yes | No form |
| `USE_EXACT_ALARM` | new | A declaration that alarms or a calendar are a core function of the app |
| Notifications of other apps (`PostedListener`) | new | No form. It belongs to the data safety form |
| Microphone, camera, calendar, activity | camera and activity are new | The data safety form. What the agent reads goes to the provider of the model that the user chose, so it is **collected** and **shared** |
| Answers written by a model | | The declaration about AI-generated content, and a way to report an answer: **Report this answer** in its menu |

There are no notices that fill the screen, so the form for these does not appear.

Texts to paste. Each says what the app really does; change them with the app.

**Accessibility service**

```text
FlutterClaw is an AI assistant that runs on the phone. With the accessibility service, an assistant does in other apps what its user asks for, such as opening an app, reading what is there, tapping and typing. The user turns the service on in the settings, after a page that explains it, and allows each app by name. A bar shows which assistant works, with a button to stop it, and touching the screen pauses it. Paying, and writing to somebody new, is asked each time. Apps about money, passwords, permissions and installing are allowed by name on the phone itself, and each step there that pays, installs, removes, gives a permission or shows a secret is asked each time. The assistant cannot use this app itself or the lock of the phone. Texts and pictures of the screen go only to the AI provider that the user has chosen, while a task runs. The app is not made only for people with disabilities, and says so (isAccessibilityTool is false).
```

Video: **Settings → What agents can use → Use other apps** with its text. Leave it once without agreeing. Then *Agree and open the
settings*, the switch, *Try it*, the card, the bar and *Stop*.

The [rules for this service](https://support.google.com/googleplay/android-developer/answer/10964491) forbid that an app “autonomously”
starts, plans and carries out actions with it, so Google may refuse the app for this even when the form is complete. Say the truth:
the user gives the task, allows each app by name, watches, and is asked before anything that counts. If Google refuses it,
[one entry of the manifest](#if-a-store-ever-complains) decides about it, and the app on GitHub keeps it.

**All apps (QUERY_ALL_PACKAGES)**

```text
The assistant opens and operates the apps that its user names, whichever they are, so it has to find any app on the phone by its name. For password managers, payment and banking apps the user gets a warning of its own before they allow one, so the app has to recognize them. The list is read when an assistant needs it. It is not used for advertising or analytics and not sold.
```

**Location in the background**

```text
The user can make a routine that runs when they arrive at or leave a place, for example "When I leave work, tell me what to buy". Android has to report the place while the app is closed. The permission is asked for only when such a routine is saved, after the app has said what it is for. The places stay on the phone; the AI provider learns only the name the user gave the place and whether they came or went.
```

Video, at most 30 seconds: **Routines → New routine → Repeat → When something happens → You arrive somewhere** with its text, the question,
and the routine that runs while the app is closed.

**Photos**

```text
The assistant can look at the newest photos when its user asks for it in a chat or from a messenger, for example "What does the receipt say that I just photographed?". The user may be away from the phone then, so the photo picker of the system cannot be used. The app reads only what the request needs, and works with "Selected photos" too. When the user adds a picture to a message, the photo picker is used.
```

**Exact alarms (USE_EXACT_ALARM)**

```text
The user asks an assistant to remind them at a time, for example "Remind me at 9 to call Ana". The phone keeps the reminder and shows it at that minute, also while the app is closed and without a network. The user sees all reminders in a list in the app and can delete them. The same goes for tasks that the user has planned for a time, such as "Every day at 8, tell me what is in my calendar". The app also uses one to start its service again after the system has ended it.
```

**Foreground service: connectedDevice** ([help](https://support.google.com/googleplay/android-developer/answer/13392821))

```text
The phone is the server of the user's own assistants. The service keeps the connections to the user's computers and messengers (WhatsApp, Telegram, Signal, Discord, Slack), so that a message to an assistant is answered while the app is closed. Without it, messages stay unanswered. A notice shows that it runs and has a button to stop it. The user turns it off with Answer all the time on the page Connect, and chooses on the page Server, under Settings, Advanced, whether it runs only while the phone charges.
```

Video: connect a computer with Hermes or OpenClaw in the app, then a messenger, leave the app, and write from another phone.

**Foreground service: microphone**

```text
A spoken conversation with an assistant, which the user starts in the app, goes on while the screen is off or another app is open. A notice shows it and ends it.
```

Video: a live call (an account of Google Gemini) that goes on while the screen is off.

**Foreground service: mediaPlayback**

```text
An assistant can play music or a podcast that its user asks for. The sound goes on while the screen is off or another app is open, with its controls on the lock screen. The service runs only while something plays, and up to ten minutes into a pause.
```

Video: an agent that plays a podcast, then the app left and the controls on the lock screen.

**Health Connect**, the same reason for each type

```text
The user asks an assistant about their own data, for example "How did I sleep this week?" or "Did I walk more than last month?". The app reads the type that the question needs, when it is asked, and shows the answer in the chat. It writes nothing, and the data is never used for advertising.
```

**Contacts**

```text
The assistant finds people by name while it works, for example "Write to Ana that I am late", and saves new ones when it is asked to. A picker cannot do that, because the user does not have the phone in hand when they write from a messenger.
```

### If a store ever complains

Nothing has to be taken out before. Each ability is a few lines, and the rest of the app goes on without them. A release for one store
only is made from a branch without these lines.

| Ability | What to remove |
|---|---|
| Using other apps | In `android/app/src/main/AndroidManifest.xml` the services `.FlutterClawAccessibilityService` and `.screen.ScreenService` and the activity `.screen.WakeActivity`. The app then shows nothing about it |
| Reading notifications | There the service `ai.flutterclaw.fc_native.posted.PostedListener`, and `PhoneAbility.notifications` in `lib/device/permissions/abilities.dart` |
| All apps | There the permission `QUERY_ALL_PACKAGES`. Agents still know the apps with an icon, by the `queries` |
| Opening apps at any time | There `SYSTEM_ALERT_WINDOW`, and the section with `appsAbove` in `lib/features/lending/apps/other_apps_page.dart` |
| Waiting for places | There `ACCESS_BACKGROUND_LOCATION`. The app then says that this phone cannot notice places |
| Newest photos | There `READ_MEDIA_IMAGES`, `READ_MEDIA_VISUAL_USER_SELECTED` and `READ_EXTERNAL_STORAGE`, and `PhoneAbility.photos` for Android in `abilities.dart` |
| The direct question about the battery | There `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`. The same button then opens the list of the system |
| Staying awake for messengers | In `lib/boot/life/reachability.dart`, `upkeepOf`: `NativeHold.whileCharging` in its last case |
| Health | There the lines `android.permission.health.*` that are not wanted |
| Live calls with the screen off | In `packages/fc_native/android/src/main/AndroidManifest.xml` the permission `FOREGROUND_SERVICE_MICROPHONE` and the type `microphone` of the service |
| Sound that goes on after leaving the app | There the permission `FOREGROUND_SERVICE_MEDIA_PLAYBACK` and the service with the type `mediaPlayback` |
| Reminders to the minute | There the permission `USE_EXACT_ALARM`, and the limit `maxSdkVersion` of `SCHEDULE_EXACT_ALARM`. Reminders may then come late until the user allows them in the settings, and the app says so |
| Linux | `android/app/src/main/jniLibs`. The app then says that there is none on this phone |

Take the same names out of `scripts/ci/check-apk.sh` and of `ManifestTest.kt`, which make sure that nothing gets lost by accident.

### App Store

- Personal data goes to an AI company only after the user agreed to it (guideline 5.1.2). The page where an account is connected says
  what is sent to whom, above the buttons, and without an account nothing is sent. Tell the reviewer where to look.
- Every permission in `ios/Runner/Info.plist` has a text that says why. Keep them true.
- On the iPhone the app reads Health data and writes entries the user asks for. Say so in the privacy answers, and never use
  that data for advertising. On Android it only reads: the manifest asks Health Connect for no permission to write.
- Background modes: `audio` for voice conversations, of which a live call goes on while the iPhone is locked, for what an agent plays, and for the
  silent sound with which the agents go on answering ([energy.md](architecture/energy.md#an-iphone-behind-other-apps)), `fetch` and `processing` for
  routines. Explain them in the review notes. If Apple ever asks about the silent sound, guideline 2.5.4 is the one to look at, and the
  default to change is that of `energy.mode`, in `availabilityOf` (`lib/boot/life/reachability.dart`).
- Location "always" is for routines that wait for a place. The notes for the reviewers say how to see it.
- The app asks for the local network, to reach your computers and to be reached by them. Explain how a reviewer
  can try it, with an account of a model provider in the review notes.
- `NSAllowsArbitraryLoadsInWebContent` is on, because the browser of the agents opens any page the user asks for, also
  one without https. Apple can ask for this reason. Everything else in the app keeps the rules of the system.
- `ITSAppUsesNonExemptEncryption` is `false` in `Info.plist`. The app has encryption of its own, though:
  backups with a password (ChaCha20-Poly1305) and signatures (Ed25519), both standard. Go through Apple's questions about
  export compliance in App Store Connect once before you submit, and change the value if the answers say so.

## Signing in with Google

The email page offers "Sign in with Google" for Gmail when the app was built with a client id. It stands in
`google.local.json` at the root, which is never committed:

```json
{ "GOOGLE_IOS_CLIENT_ID": "<number>-<letters>.apps.googleusercontent.com" }
```

`scripts/build-release.sh` passes it on; by hand, add `--dart-define-from-file=google.local.json`. To make one, in a
Google Cloud project of your own: enable the Gmail API, fill in the consent screen (external), and create an OAuth client of
type iOS with the bundle id. No secret belongs to it. Without it the app offers passwords for apps only.

While the consent screen is in testing, only the test users listed there get in, and their sign-in ends after seven days.
Opening it to everybody needs Google's verification, and for the scope of all mail a yearly security assessment. There is no
client for Android yet.

## Registering the app at other services

Most connectors need nothing: the app introduces itself to the service when somebody signs in. A few services know only apps
that somebody has registered there by hand, with an account of their own. The ids they give stand in `connectors.local.json` at the
root, which is never committed:

```json
{ "DROPBOX_APP_KEY": "<app key>", "GITHUB_CLIENT_ID": "<client id>" }
```

`scripts/build-release.sh` passes it on; by hand, add `--dart-define-from-file=connectors.local.json`. Each of the two can be missing:
without the id Dropbox is not among the connectors, and GitHub takes a key. For the workflow `stores` they are **variables** of the
repository (**Settings → Secrets and variables → Actions → Variables**), `DROPBOX_APP_KEY` and `APP_CLIENT_ID_AT_GITHUB`, because GitHub
allows no name that begins with `GITHUB_`. They are no secrets, as everybody finds them in the app. The **secret** that both services offer as
well is never needed: do not make one, and never put it anywhere in the app. Another app that is built from this code needs a
registration of its own.

What the services want was looked up in January 2027.

### GitHub

1. [Register a new OAuth app](https://github.com/settings/applications/new), best in the organization of the project: its settings, **Developer
   settings → OAuth apps**.
2. *Application name* `FlutterClaw`, *Homepage URL* the page of the project, *Authorization callback URL* `http://127.0.0.1/mcp/callback`. The
   app does not use the last one, but the form wants it.
3. Turn on **Enable Device Flow**. Without it every sign-in is refused.
4. Register it and copy the **Client ID**.

People type a code on the page of GitHub, because GitHub wants a secret of apps that the browser comes back to. GitHub itself
advises to turn this on only where it is needed: somebody could send another person a code and ask them to type it in. That is why the
app says what the code is for, and never sends one.

There is no review and no limit of users. An organization can forbid such apps to its members until an owner agrees; they can
choose **Use a key instead**, or enter a key later with **Edit** on the page of GitHub in the app.

### Dropbox

1. [Create an app](https://www.dropbox.com/developers/apps): **Scoped access**, **Full Dropbox**, and the name `FlutterClaw`.
2. **Permissions**: turn on `account_info.read`, `files.metadata.read`, `files.metadata.write`, `files.content.read`,
   `files.content.write`, `sharing.read`, `sharing.write`, `file_requests.read` and `file_requests.write`, and save. The app asks for exactly
   these, and Dropbox refuses a sign-in that wants one which is off.
3. **Settings → Redirect URIs**: add these three, exactly as they stand here. The second and third are for a phone on which the first port is taken.
   - `http://127.0.0.1:28741/mcp/callback`
   - `http://127.0.0.1:28742/mcp/callback`
   - `http://127.0.0.1:28743/mcp/callback`
4. There too, turn on **Allow public clients**, and choose **Enable additional users**. Otherwise only you can sign in.
5. Copy the **App key**.

Up to 500 people can connect. When 50 have, Dropbox wants you to **Apply for production** within two weeks, or nobody new gets in. The form asks for
an icon, a description and the [privacy policy](privacy.md).

### Those that are not worth it, or not possible

| Service | Why |
|---|---|
| Slack | Only an app in the Slack Marketplace works outside the workspace of whoever made it, and that wants functions inside Slack |
| Figma | Lets in only clients that it has approved itself. There is a waiting list |
| HubSpot | Wants a secret, which an app on a phone cannot keep, and allows few customers before a review |
| Google Drive | An app for Android has to sign in with the services of Google Play instead of the browser. Without a review it sees only files it has made, or that the user picks |
| Gmail | Reading mail needs a review of several weeks, and possibly a paid assessment each year. Email works with a password for apps |

Until then, people reach them through Zapier.
