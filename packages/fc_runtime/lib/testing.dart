/// Stand-ins for the phone and the model, for tests of the runtime and of what
/// is built on it. Start with `TestRuntime`.
library;

export 'package:fc_llm/testing.dart' show ScriptedReply;

export 'src/energy/local_energy.dart' show LocalEnergy;
export 'src/testing/damaged_page.dart';
export 'src/testing/dying_disk.dart';
export 'src/testing/fake_channels.dart';
export 'src/testing/fake_host.dart';
export 'src/testing/fake_time.dart';
export 'src/testing/fake_tool.dart';
export 'src/testing/scripted_model.dart';
export 'src/testing/shifted_clock.dart';
export 'src/testing/test_runtime.dart';
