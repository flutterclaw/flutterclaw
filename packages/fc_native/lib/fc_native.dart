/// What FlutterClaw needs from the phone: staying available, notifications, the
/// Linux sandbox, and the abilities of the device for agents. Start with
/// [Native].
library;

export 'src/api/native.dart';
export 'src/api/native_device.dart';
export 'src/api/native_exception.dart' show NativeErrorCode, NativeException;
export 'src/api/native_notices.dart';
export 'src/api/native_papers.dart';
export 'src/api/native_posted.dart';
export 'src/api/native_sandbox.dart';
export 'src/api/native_screen.dart';
export 'src/api/native_system.dart';
export 'src/device.g.dart' hide DeviceHostApi;
export 'src/notices.g.dart' hide NoticesHostApi;
export 'src/papers.g.dart' hide PapersHostApi;
export 'src/posted.g.dart' hide PostedHostApi;
export 'src/sandbox.g.dart' hide SandboxHostApi;
export 'src/screen.g.dart' hide ScreenHostApi;
export 'src/system.g.dart' hide SystemHostApi;
