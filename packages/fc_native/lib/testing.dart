/// Stand-ins for the phone, in memory. They answer like a phone that allows
/// everything, remember what they were asked, and let a test play the user.
library;

import 'fc_native.dart';
import 'src/testing/fake_built_in.dart';
import 'src/testing/fake_device.dart';
import 'src/testing/fake_ear.dart';
import 'src/testing/fake_hearing.dart';
import 'src/testing/fake_intents.dart';
import 'src/testing/fake_line.dart';
import 'src/testing/fake_lock.dart';
import 'src/testing/fake_notices.dart';
import 'src/testing/fake_papers.dart';
import 'src/testing/fake_pill.dart';
import 'src/testing/fake_places.dart';
import 'src/testing/fake_playing.dart';
import 'src/testing/fake_posted.dart';
import 'src/testing/fake_sandbox.dart';
import 'src/testing/fake_screen.dart';
import 'src/testing/fake_speech_file.dart';
import 'src/testing/fake_system.dart';
import 'src/testing/fake_voice.dart';

export 'src/testing/fake_built_in.dart';
export 'src/testing/fake_device.dart';
export 'src/testing/fake_ear.dart';
export 'src/testing/fake_hearing.dart';
export 'src/testing/fake_intents.dart';
export 'src/testing/fake_line.dart';
export 'src/testing/fake_lock.dart';
export 'src/testing/fake_notices.dart';
export 'src/testing/fake_papers.dart';
export 'src/testing/fake_pill.dart';
export 'src/testing/fake_places.dart';
export 'src/testing/fake_playing.dart';
export 'src/testing/fake_posted.dart';
export 'src/testing/fake_sandbox.dart';
export 'src/testing/fake_screen.dart';
export 'src/testing/fake_speech_file.dart';
export 'src/testing/fake_system.dart';
export 'src/testing/fake_voice.dart';

/// All fakes together, and [native] made of them.
final class FakeNative {
  final system = FakeSystem();
  final lock = FakeLock();
  final notices = FakeNotices();
  final device = FakeDevice();
  final posted = FakePosted();
  final places = FakeNativePlaces();
  final papers = FakePapers();
  final hearing = FakeHearing();
  final ear = FakeEar();
  final voice = FakeSpeaker();
  final line = FakeLine();
  final playing = FakePlaying();
  final speechFile = FakeSpeechFile();
  final sandbox = FakeSandbox();
  final screen = FakeScreen();
  final pill = FakePill();
  final intents = FakeIntents();
  final builtIn = FakeBuiltIn();

  late final native = Native(
    system: system,
    lock: lock,
    notices: notices,
    device: device,
    posted: posted,
    places: places,
    papers: papers,
    hearing: hearing,
    ear: ear,
    voice: voice,
    line: line,
    playing: playing,
    speechFile: speechFile,
    sandbox: sandbox,
    screen: screen,
    pill: pill,
    intents: intents,
    builtIn: builtIn,
  );
}
