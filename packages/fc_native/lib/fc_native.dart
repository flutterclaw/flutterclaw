/// What FlutterClaw needs from the phone: staying available, notifications, the
/// Linux sandbox, and the abilities of the device for agents. Start with
/// [Native].
library;

export 'src/api/native.dart';
export 'src/api/native_built_in.dart';
export 'src/api/native_device.dart';
export 'src/api/native_ear.dart';
export 'src/api/native_exception.dart' show NativeErrorCode, NativeException;
export 'src/api/native_hearing.dart';
export 'src/api/native_intents.dart';
export 'src/api/native_line.dart';
export 'src/api/native_lock.dart';
export 'src/api/native_notices.dart';
export 'src/api/native_papers.dart';
export 'src/api/native_pill.dart';
export 'src/api/native_places.dart';
export 'src/api/native_playing.dart';
export 'src/api/native_posted.dart';
export 'src/api/native_sandbox.dart';
export 'src/api/native_screen.dart';
export 'src/api/native_speech_file.dart';
export 'src/api/native_system.dart';
export 'src/api/native_voice.dart';
export 'src/built_in.g.dart' hide BuiltInHostApi;
export 'src/device.g.dart' hide DeviceHostApi;
export 'src/hearing.g.dart' hide HearingHostApi;
export 'src/intents.g.dart' hide IntentsHostApi;
export 'src/line.g.dart' hide LineHostApi;
export 'src/lock.g.dart' hide LockHostApi;
export 'src/notices.g.dart' hide NoticesHostApi;
export 'src/papers.g.dart' hide PapersHostApi;
export 'src/pill.g.dart' hide PillHostApi;
export 'src/places.g.dart' hide PlacesHostApi;
export 'src/playing.g.dart' hide PlayingHostApi;
export 'src/posted.g.dart' hide PostedHostApi;
export 'src/sandbox.g.dart' hide SandboxHostApi;
export 'src/screen.g.dart' hide ScreenHostApi;
export 'src/system.g.dart' hide SystemHostApi;
export 'src/voice.g.dart' hide VoiceHostApi;
