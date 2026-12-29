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

CI also builds the Android app and runs the iOS tests on a Mac. The workflow `devices` walks through the app on simulators and
emulators; look at the pictures of its last run, see [device-tests.md](device-tests.md). What only real phones prove is in
[device-checks.md](device-checks.md).

The rules of time zones come with the package `timezone`. Update it with
`flutter pub upgrade timezone` when its changelog names a newer IANA release, and change `bundledZones` in
`packages/fc_runtime/lib/src/kernel/zones.dart`; a test compares the two.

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
| `ai.flutterclaw.flutterclaw` | HealthKit, Communication Notifications, Time Sensitive Notifications |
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
| `flutterclaw-<version>-<build>-play.aab` | Google Play |
| `flutterclaw-<version>-<build>-full.apk` | GitHub |
| `flutterclaw-<version>-<build>.ipa` | App Store Connect |

Without `android/key.properties` the script stops. `--debug-signing` builds anyway, for tests only, and marks the
files `debug-signed`.

### The two Android editions

Both have the id `ai.flutterclaw.flutterclaw` and need Android 8 or later.

- `play` follows the rules of Google Play.
- `full` adds the Linux sandbox, operating other apps, reading notifications of other apps, access to photos, watching places while the
  app is closed, and asking directly for the exception from battery optimization.

A phone can change from one to the other only if both carry the same signature. With Play App Signing, that means
giving Google your own app signing key. The Play Console shows the certificate it uses under **App signing**: compare it with the one
in step 4.

F-Droid itself takes neither: the code that reads QR codes is not free software (ML Kit of Google), and `full` holds programs that
were built before.

Android will ask for a developer whose identity is known also for apps that do not come from a store, country by country since
September 2026. Register the package name and the key of `full` in the
Play Console (or in the [Android Developer Console](https://developer.android.com/developer-verification)), or phones in those
countries will refuse the APK.

`scripts/ci/check-apk.sh <apk> <play|full>` fails when an APK holds what its edition must not, or grew too large.
It runs on Linux. To check the `play` edition, build its APK with `flutter build apk --release --flavor play`.

## 6. Publish on GitHub

First bring the work to `master`: the app and the stores show the privacy policy from there.

```sh
git tag v2.0.0
git push origin v2.0.0
awk '/^## /{n++; next} n==1' CHANGELOG.md > build/notes.md    # only the newest version
gh release create v2.0.0 --title "v2.0.0" --notes-file build/notes.md build/release/flutterclaw-2.0.0-21-full.apk
```

Add `--draft` to look at it first.

## 7. The Linux sandbox

On Android only `full` has it. It has two parts there, and two on iOS.

**PRoot** runs the Linux programs on Android. Its binaries are in the repository, under `android/app/src/full/jniLibs`. To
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
  there over version 1, look whether everything moved in, and only then promote it to production, first for a part of the users.
- **App Store:** upload the `.ipa` with [Transporter](https://apps.apple.com/app/transporter/id1450874784). After some minutes it is
  in App Store Connect under **TestFlight**. Install it from there over version 1, then choose the build in the version you submit,
  with a phased release.
  China asks for a permit of its own for services with an AI, and the app offers providers that have none there. Unless you have one, leave
  out mainland China under **Pricing and Availability**.

The icons are drawn by `python3 scripts/make-icons.py` from `assets/logo.png`: a light, a dark and a tinted one for iOS, two layers
for Android. On a Mac with Xcode 26 or later you can go one step further and make a layered icon in Icon Composer from the same
picture, so that Liquid Glass can work with it.

### Google Play (`play`)

Everything here is under **Policy and programs → App content**, except the listing.

| What the app has | What Play asks for |
|---|---|
| Foreground service of the type `connectedDevice` | A declaration with a video: the user sets up an agent with an account, or chooses **All the time** under **Settings → Advanced → When agents can be reached**, and the app keeps the connections to the computers and messengers of the user. Without it, messages to the agent stay unanswered ([help](https://support.google.com/googleplay/android-developer/answer/13392821)) |
| Foreground service of the type `microphone` | The same, with a video of a live call (an account of Google Gemini) that goes on while the screen is off |
| Foreground service of the type `mediaPlayback` | The same, with a video of an agent that plays a podcast: the sound goes on after leaving the app, with its controls on the lock screen. It runs only while something plays, and up to ten minutes into a pause |
| Health Connect: steps, distance, exercise, heart rate, sleep, energy, oxygen, weight | The declaration for health apps, with a reason for each type, and the same reasons in the privacy policy |
| Location while the app is used | The data safety form. No declaration: that is only for location in the background |
| Microphone, camera, calendar, contacts, activity | The data safety form. What the agent reads goes to the provider of the model that the user chose, so it is **collected** and **shared** |
| Contacts, for finding and saving people | A declaration, once the app is built for Android 17 (`targetSdk` 37). The reason: an agent is a personal assistant that finds people by name while it works, which a picker cannot do. Exact location gets one too |
| Answers written by a model | The declaration about AI-generated content, and a way to report an answer: **Report this answer** in its menu |
| Notifications | Nothing. The user is asked on the phone |

The app asks for none of the permissions with a declaration of their own beyond these: no exact alarms, no location in
the background, no photo access (the picker of the system needs none), no list of installed apps, no accessibility
service, no access to notifications, no direct question about battery optimization. `check-apk.sh` fails if one slips into `play`.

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
