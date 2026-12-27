import 'package:meta/meta.dart';

import 'native_device.dart';
import 'native_exception.dart';
import 'native_notices.dart';
import 'native_papers.dart';
import 'native_posted.dart';
import 'native_sandbox.dart';
import 'native_screen.dart';
import 'native_system.dart';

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
    required this.notices,
    required this.device,
    required this.posted,
    required this.papers,
    required this.sandbox,
    required this.screen,
  });

  factory Native.platform() => Native(
    system: PlatformSystem(),
    notices: PlatformNotices(),
    device: PlatformDevice(),
    posted: PlatformPosted(),
    papers: PlatformPapers(),
    sandbox: PlatformSandbox(),
    screen: PlatformScreen(),
  );

  final NativeSystem system;
  final NativeNotices notices;
  final NativeDevice device;
  final NativePosted posted;
  final NativePapers papers;
  final NativeSandbox sandbox;
  final NativeScreen screen;
}
