# Tests on simulators and emulators

`.github/workflows/devices.yml` runs the app on an iPhone, an iPad, an Android phone and an Android tablet, walks through it
like a person, and keeps the pictures of every screen, and films from Android, for seven days as artifacts of the run. It starts
every Monday, after a change of the tests themselves, and by hand: do that after a change of the app that may matter to it. By
hand you can also choose a part of it, because Macs are rare on GitHub: a job that none has taken after 15 minutes ends as
"cancelled", which says nothing about the app. What only a real phone can prove is in [device-checks.md](device-checks.md).

There are four journeys in `test/devices`:

- **`tour.journey`** shows every important screen, with a life that is made up (`tour_main.dart`). It runs in light, dark, with
  large text and in a large window. Look at its pictures after a change of the design. The iPad shows a sheet beside the
  sidebar in light (`ios-ipad`) and in dark (`ios-ipad-dark`): the system dims the one half and Flutter the other.
- **`app.journey`** uses the app as it is, from the first start on: account, chat, permission, a kill in the middle of an
  answer, an agent that uses another app, and clients of Hermes and OpenClaw that connect to the phone. `companion.dart` plays the
  model and the other computers. On the newer of the two versions of Android it is the app as people get it, a release build.
- **`moving.journey`** starts it for the first time on a phone with the data of version 1, which `old_home.dart` writes: what has
  arrived, which account is the user's own, and an old chat that goes on.
- **`whatsapp.journey`** links the app as people get it to the real WhatsApp, until its servers have sent the code that somebody
  would scan. It asks nothing of any number. It starts only by hand, as `whatsapp`, because these are the servers of somebody else.

`flutter test test/devices` walks through all of them without a phone, so a text that changes or a step that no longer fits is
noticed in two minutes. The pages, the agents and the gateway are the real ones there too. What the system of a phone shows is played,
and a step that waits for minutes ends its chapter.

`.github/workflows/quiet.yml` measures on an Android emulator, with the app as people get it, how fast it starts and what it
costs while nobody uses it: time of the processor, threads that wake up, pictures that are drawn, writes, packets, wake locks,
alarms. The table is in the summary of the run. It fails only when something is far beyond what is normal. What the numbers mean
is in [architecture/performance.md](architecture/performance.md).

## Steps

A journey is a text file with one step a line. Things are called by what a screen reader says: the name itself, or its
beginning, or a part of it.

| Step | What it does |
|---|---|
| `chapter <name>` | Begins a part. After a step that fails, the journey goes on with the next one |
| `open [welcome]` | Leaves the app and starts it anew; with `welcome` as if it had just been installed (only in the tour) |
| `tap <name>`, `hold <name>` | Touches something, and moves it into view first |
| `see <name>`, `gone <name>` | Waits until something is there, or not there any more |
| `await <name>` | Like `see`, for five minutes |
| `write <text>` | Puts it into the field that has the focus |
| `keyboard up`, `keyboard down` | Android: waits for the keyboard, which must not cover the field, or until it is gone |
| `type <text>` | Android: waits for the keyboard, and presses its keys, which go to whatever window has them |
| `back` | Goes back the way of the system |
| `drag up [name]`, `drag down [name]` | Moves the finger, beginning in the lower half, above the keyboard, or at something. In a wide window the next step goes on looking in that list |
| `turn landscape`, `turn portrait` | Turns the device |
| `leave`, `return`, `kill` | Goes to the home screen, comes back, ends the process |
| `link <address>` | Opens a link from outside |
| `allow <button>` | Answers a question of the system |
| `allow-if-asked <button>` | The same for a question that not every version of the system asks |
| `shot <name>` | Takes a picture when the screen has come to rest, and writes down what a screen reader finds |
| `read <name>` | Remembers what is said there, as `$answer` |
| `ask <path>` | Asks the companion, and remembers the answer as `$answer` |
| `shell <command>` | Android: runs a command of `adb shell` |

`ios:`, `android:`, `phone:` and `tablet:` before a step limit it to these.

## Running them yourself

```sh
scripts/ci/ios-devices.sh build test/devices/tour_main.dart      # on a Mac
scripts/ci/ios-devices.sh tour light                      # or dark, text, ipad

scripts/ci/android-devices.sh build test/devices/tour_main.dart
scripts/ci/android-devices.sh start 36                           # on Linux with KVM
scripts/ci/android-devices.sh tour light                  # or dark, large, tablet
```

With `build lib/main.dart`, `app` walks through the other two journeys.
`FILM=1` makes a film on a Mac too. The machines of GitHub are too weak to do it beside a simulator.

```sh
MODE=release scripts/ci/android-devices.sh build lib/main.dart
scripts/ci/android-devices.sh start 36
scripts/ci/android-quiet.sh
```

The results are in `build/devices`. The emulator crashes now and then while an app draws, so the Android tour takes every chapter
by itself and goes on with a new emulator. A simulator of iOS sometimes stops answering on the way: then the journey begins once
more with a new one, and what the first one has left is in a directory whose name ends in `-ill`.

A device that is busy loses a touch now and then, or takes it for a long one. When nothing has come of a touch, the journey
touches once more, the way a person does, and `journey.log` says so behind the step. Look there after a run that went well too:
it can also be the app that did not listen.
