/// Stand-ins for the phone, in memory. They answer like a phone that allows
/// everything, remember what they were asked, and let a test play the user.
library;

import 'fc_native.dart';
import 'src/testing/fake_device.dart';
import 'src/testing/fake_notices.dart';
import 'src/testing/fake_papers.dart';
import 'src/testing/fake_posted.dart';
import 'src/testing/fake_sandbox.dart';
import 'src/testing/fake_screen.dart';
import 'src/testing/fake_system.dart';

export 'src/testing/fake_device.dart';
export 'src/testing/fake_notices.dart';
export 'src/testing/fake_papers.dart';
export 'src/testing/fake_posted.dart';
export 'src/testing/fake_sandbox.dart';
export 'src/testing/fake_screen.dart';
export 'src/testing/fake_system.dart';

/// All fakes together, and [native] made of them.
final class FakeNative {
  final system = FakeSystem();
  final notices = FakeNotices();
  final device = FakeDevice();
  final posted = FakePosted();
  final papers = FakePapers();
  final sandbox = FakeSandbox();
  final screen = FakeScreen();

  late final native = Native(
    system: system,
    notices: notices,
    device: device,
    posted: posted,
    papers: papers,
    sandbox: sandbox,
    screen: screen,
  );
}
