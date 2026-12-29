/// A phone that lives in memory, for tests of everything built on `Phone`.
///
/// Start with `FakePhone`. A test fills it, decides what the user does, and
/// reads afterwards what was asked of it.
library;

export 'src/testing/fake_control.dart' show PhoneCall;
export 'src/testing/fake_doors.dart';
export 'src/testing/fake_everyday.dart';
export 'src/testing/fake_health.dart';
export 'src/testing/fake_papers.dart';
export 'src/testing/fake_personal.dart';
export 'src/testing/fake_phone.dart';
export 'src/testing/fake_pictures.dart';
export 'src/testing/fake_planned_notices.dart';
export 'src/testing/fake_screen.dart';
export 'src/testing/fake_sign_ins.dart';
export 'src/testing/fake_web.dart';
export 'src/testing/rule_zone.dart';
export 'src/tools/support/local_zone.dart';
