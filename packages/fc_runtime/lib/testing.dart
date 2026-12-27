/// Stand-ins for the phone and the model, for tests of the runtime and of what
/// is built on it. Start with `TestRuntime`.
library;

export 'package:fc_llm/testing.dart' show ScriptedReply;

export 'src/testing/fake_channels.dart';
export 'src/testing/fake_host.dart';
export 'src/testing/fake_tool.dart';
export 'src/testing/scripted_model.dart';
export 'src/testing/test_runtime.dart';
