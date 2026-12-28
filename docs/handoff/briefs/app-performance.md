Read /tmp/claude-0/s/995877524076/scratchpad/agent-brief.md first and follow it. Your key: perf.

# Task: the app is fast and quiet on a mid-range phone
The app is complete (lib/, packages/fc_design, packages/fc_client; read docs/architecture/{README,performance,energy,design}.md). The runtime has been measured and tuned already (performance.md). You measure and tune everything between the runtime and the glass: start, screens, chats, lists, memory, size. Measure first, change second, measure again; a change without a number behind it does not go in.

## How to measure without a phone
If /home/user/lab/desk exists, use it: the whole app runs there as a Linux desktop app already (README.md there). Otherwise: Flutter runs on this machine as a Linux desktop app in profile mode, which is compiled code like on a phone (GTK 3, clang, ninja, cmake and Xvfb are installed; `flutter precache --linux` once). Raster times are worthless here (software rendering); the times of the UI thread, numbers of builds, layouts and allocations are what you compare. Do not add a `linux/` folder to the repository: copy the repository to /home/user/lab/perf (without build folders), run `flutter create --platforms=linux .` there, replace plugins that have no Linux part by the fakes of test/support, and start one of your scenarios with `xvfb-run`.
The scenarios themselves belong to the repository as `integration_test/performance_test.dart` with the data of test/support, so that somebody with a phone can run them with `flutter test integration_test/performance_test.dart --profile` (or `flutter drive`); say how in docs/architecture/performance.md. The CPU of this machine is shared with others: repeat, take medians, compare with a build of the state before your change on the same machine at the same time.

## Scenarios
1. Start: from `main()` to the first frame, and to a usable list of chats, with a node that needs two seconds. Nothing may wait for the daemon isolate, a plugin, the network or a font.
2. The list of chats with 500 chats of five machines: open, scroll, one chat changes ten times a second.
3. A chat of 2,000 messages with code, tables, pictures, tool runs and thoughts: open (first frame, complete), fling to the top and back, jump to the end, load earlier messages.
4. A reply of 20 KB that arrives at 50 and at 200 tokens per second with a table and a long code block, with the reader at the end and with the reader further up. What is rebuilt and laid out per arriving piece?
5. Typing in the composer with 10 KB in it, and with a list of slash commands open.
6. 400 models with search; 300 routines; 1,000 skills in the search for skills; the log; a file of 1 MB in the file viewer.
7. Changing between the destinations, opening and closing 20 chats, rotating and resizing a large window: memory afterwards compared with before (leaks of controllers, subscriptions, images; package leak_tracker works in tests).
8. Nothing: no frame, no timer, no isolate message in 60 seconds on every first page and in a chat whose agent does not work. With the app in the background nothing at all of lib/ and fc_design.

## Look especially for
- `watch` of too much (a whole page that rebuilds for one field), work in `build`, lists that are not lazy, `IntrinsicHeight`, `saveLayer` (opacity, clips with antialiasing, blurs in lists), shadows and blurs that are painted again each frame, pictures decoded larger than shown, JSON or Markdown parsed on the UI isolate twice, `RegExp` compiled per call, timers that go on when a page is not visible, animations without `RepaintBoundary`.
- Native bars and views (packages/fc_design/lib/src/native, packages/fc_native/ios): messages to the platform per frame while scrolling.
- Size: `flutter build apk --release --flavor play --target-platform android-arm64 --analyze-size` (ask for the machine: `/home/user/lab/bin/heavy`; only one Gradle at a time, look with `ps` whether somebody else builds). What is large and not needed: assets, fonts, icons, plugins, licenses, code that is never reached? Compare with version 1 (audit files `fc-native.md`, `flutter-platform.md` have its numbers).

## Result
Fixes with tests that keep them (numbers of builds and layouts, not times). docs/architecture/performance.md gets a part about the app: budgets (120 Hz: 8 ms; what a scenario may rebuild), the numbers before and after with the machine they come from, and how to repeat them on a phone. Say plainly that no phone has measured anything yet.
Others may work in lib/ at the same time: re-read a file right before you edit it. Finish: format, analysis, tests of fc_design, fc_client and the app.

## Night (28 Dec): what has changed since this was written
- The app runs on real systems now: `.github/workflows/devices.yml` starts it on an Android emulator (API 34 and 36, KVM) and on iPhone and iPad simulators, driven by journeys (docs/device-tests.md, test/devices/*.journey, android/journeys, ios/RunnerUITests, scripts/ci/*-devices.sh). The colleague `devices` (agent abc50c76608d3fb5d) owns these files: agree with it before you add to them, and push nothing yourself. That is your best source of numbers. Add a job or chapter "quiet and quick" that prints one table into the summary of the run and fails only far beyond the budget:
  - Android, release build: cold start five times (`am start -W`, TotalTime, and "Displayed"/"Fully drawn" if the app reports it), memory after start and after a chat (`dumpsys meminfo`: PSS, native, graphics), and then the app left alone for five minutes: in front, in the background with "always available" off, and with it on. For each: processor time of all its processes (`/proc/<pid>/stat`), number of context switches of the UI thread, frames drawn (`dumpsys gfxinfo`), alarms and jobs (`dumpsys alarm`, `jobscheduler`), wake locks and their time (`dumpsys power`, `dumpsys batterystats --charged`), open sockets, writes to the storage (`/proc/<pid>/io`).
  - iOS simulator: XCTApplicationLaunchMetric, XCTMemoryMetric and XCTCPUMetric in the UI tests (release configuration if the simulator allows it), processor time of the process while idle.
  Say with every number that it comes from an emulator; the number of wake-ups, frames, alarms, locks and writes is what carries over to a phone, milliseconds do not.
- Sizes: the jobs "Android: play/full" of ci.yml print the sizes of the APKs (scripts/ci/check-apk.sh); compare with flutterclaw-1.0.19.apk of the releases page of version 1 (`gh api repos/flutterclaw/flutterclaw/releases/tags/v1.0.19`).
- Two older findings for you: `EnergyState` is known to the UI since finish_settings (haptics, blur, prefetching from the saver level down): check that it is so; the fleet has no way to let idle machines rest when memory is low.
- The computer is shared by twenty others: numbers of builds and layouts are reliable here, times are not. At most one heavy command at a time, always through /home/user/lab/bin/heavy. Write `READY <hh:mm> <paths>` into progress/perf.md whenever a part is whole.
