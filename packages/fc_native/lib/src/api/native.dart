import 'package:meta/meta.dart';

import 'native_built_in.dart';
import 'native_device.dart';
import 'native_ear.dart';
import 'native_exception.dart';
import 'native_hearing.dart';
import 'native_intents.dart';
import 'native_line.dart';
import 'native_lock.dart';
import 'native_notices.dart';
import 'native_papers.dart';
import 'native_pill.dart';
import 'native_places.dart';
import 'native_playing.dart';
import 'native_posted.dart';
import 'native_sandbox.dart';
import 'native_screen.dart';
import 'native_speech_file.dart';
import 'native_system.dart';
import 'native_voice.dart';

/// Everything the phone offers. Make one for the whole app: the native side
/// gives its events to one listener.
///
/// All calls fail with a [NativeException] and nothing else. Where the native
/// half is missing, as in tests, wishes are ignored and questions answered with
/// the least that is true.
@immutable
final class Native {
  const Native({
    required this.system,
    required this.lock,
    required this.notices,
    required this.device,
    required this.posted,
    required this.places,
    required this.papers,
    required this.hearing,
    required this.ear,
    required this.voice,
    required this.line,
    required this.playing,
    required this.speechFile,
    required this.sandbox,
    required this.screen,
    required this.pill,
    required this.intents,
    required this.builtIn,
  });

  factory Native.platform() => Native(
    system: PlatformSystem(),
    lock: PlatformLock(),
    notices: PlatformNotices(),
    device: PlatformDevice(),
    posted: PlatformPosted(),
    places: PlatformPlaces(),
    papers: PlatformPapers(),
    hearing: PlatformHearing(),
    ear: PlatformEar(),
    voice: PlatformSpeaker(),
    line: PlatformLine(),
    playing: PlatformPlaying(),
    speechFile: PlatformSpeechFile(),
    sandbox: PlatformSandbox(),
    screen: PlatformScreen(),
    pill: PlatformPill(),
    intents: PlatformIntents(),
    builtIn: PlatformBuiltIn(),
  );

  final NativeSystem system;
  final NativeLock lock;
  final NativeNotices notices;
  final NativeDevice device;
  final NativePosted posted;
  final NativePlaces places;
  final NativePapers papers;
  final NativeHearing hearing;
  final NativeEar ear;
  final NativeSpeaker voice;
  final NativeLine line;
  final NativePlaying playing;
  final NativeSpeechFile speechFile;
  final NativeSandbox sandbox;
  final NativeScreen screen;
  final NativePill pill;
  final NativeIntents intents;
  final NativeBuiltIn builtIn;
}
