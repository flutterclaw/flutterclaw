// The language model that the system brings with it: Apple Intelligence on iOS,
// Gemini Nano on Android. And open ones, which run inside the app.
// Generate with tool/gen_pigeon.sh.
import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'fc_native',
    dartOut: 'lib/src/built_in.g.dart',
    kotlinOut: 'android/src/main/kotlin/ai/flutterclaw/fc_native/BuiltIn.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'ai.flutterclaw.fc_native',
      errorClassName: 'NativeError',
      includeErrorClass: false,
    ),
    swiftOut: 'ios/fc_native/Sources/fc_native/BuiltIn.g.swift',
    swiftOptions: SwiftOptions(
      errorClassName: 'NativeError',
      includeErrorClass: false,
    ),
  ),
)
enum BuiltInReadiness {
  /// This phone has no such model, or its system is too old.
  none,

  /// The user can turn it on in the settings of the system.
  off,

  /// It has to be downloaded first, with `download`.
  missing,

  /// The system is getting it.
  loading,
  ready,
}

class BuiltInStatus {
  BuiltInStatus({
    required this.readiness,
    required this.contextWindow,
    required this.takesTools,
  });

  final BuiltInReadiness readiness;

  /// Tokens for a question and its answer together. Zero while nobody knows.
  final int contextWindow;

  /// Whether it can ask for tools.
  final bool takesTools;
}

enum BuiltInRole { user, assistant, tool }

/// One message. That of a tool answers the call [callId] of the tool
/// [toolName].
class BuiltInTurn {
  BuiltInTurn({
    required this.role,
    required this.text,
    required this.calls,
    required this.images,
    this.callId,
    this.toolName,
  });

  final BuiltInRole role;
  final String text;
  final List<BuiltInCall> calls;
  final String? callId;
  final String? toolName;

  /// Files of pictures, only for an open model that sees them.
  final List<String> images;
}

/// The model wants a tool to run. [argumentsJson] is an object.
class BuiltInCall {
  BuiltInCall({
    required this.id,
    required this.name,
    required this.argumentsJson,
  });

  /// Empty when the system gives none.
  final String id;
  final String name;
  final String argumentsJson;
}

/// [purpose] tells the model when to ask for it, and [parametersJson] is a JSON
/// schema of an object.
class BuiltInTool {
  BuiltInTool({
    required this.name,
    required this.purpose,
    required this.parametersJson,
  });

  final String name;
  final String purpose;
  final String parametersJson;
}

/// An open model in a file of LiteRT-LM.
class OpenModel {
  OpenModel({
    required this.path,
    required this.cacheDirectory,
    required this.contextWindow,
    required this.looksAhead,
    required this.seesImages,
    required this.topK,
    required this.topP,
    required this.temperature,
  });

  final String path;

  /// Where the engine keeps what it has prepared for the graphics chip. It has to
  /// exist, and belongs to this model alone.
  final String cacheDirectory;

  /// Whether the part of the model that looks at pictures is used.
  final bool seesImages;

  /// Tokens for a question and its answer together.
  final int contextWindow;

  /// Whether the file has a second, small model that guesses the next words.
  final bool looksAhead;
  final int topK;
  final double topP;

  /// Unless the request has another one.
  final double temperature;
}

/// The last of [turns] is what the model answers. [id] is made by the caller.
class BuiltInRequest {
  BuiltInRequest({
    required this.id,
    required this.system,
    required this.turns,
    required this.tools,
    this.temperature,
    this.maxOutputTokens,
    this.openModel,
  });

  final String id;
  final String system;
  final List<BuiltInTurn> turns;
  final List<BuiltInTool> tools;
  final double? temperature;
  final int? maxOutputTokens;

  /// Which one answers. Null for that of the system.
  final OpenModel? openModel;
}

/// Whether this phone can run open models.
class OpenModelAbility {
  OpenModelAbility({required this.isPossible, required this.memoryBytes});

  final bool isPossible;

  /// All the memory of the phone.
  final int memoryBytes;
}

/// Why there is no answer.
enum BuiltInFailure {
  /// Question and answer do not fit into the context window.
  tooLong,

  /// The system does not let the model talk about this.
  refused,

  /// It works for somebody else.
  busy,

  /// The app has used it too much for now.
  quota,

  /// Only while the app is on the screen.
  background,

  /// The status has changed: ask for it.
  unavailable,

  /// It does not speak the language of the question.
  language,
  failed,
}

@HostApi()
abstract class BuiltInHostApi {
  @async
  BuiltInStatus status();

  /// What `answer` and `download` tell.
  Stream<BuiltInEvent> events();

  /// Returns at once. The answer comes with the events, and ends with
  /// [BuiltInAnswered] or [BuiltInFailed]. The model never runs a tool: it ends
  /// its answer with the calls.
  void answer(BuiltInRequest request);

  /// Nobody waits for the answer to [id] any more. No event follows.
  void cancel(String id);

  /// Has the system get the model, and returns when it is there. The progress
  /// comes with the events. Fails with `noSpace`, and with `unsupported` where
  /// the user has to do it.
  @async
  void download();

  OpenModelAbility openModelAbility();

  /// Frees the memory of the open model that answered last, which otherwise stays
  /// for some minutes, and returns when its files can be deleted.
  @async
  void closeOpenModel();
}

sealed class BuiltInEvent {}

/// A piece of the answer, to be put after those before.
class BuiltInText extends BuiltInEvent {
  BuiltInText(this.id, this.text);

  String id;
  String text;
}

/// The answer is complete, or it is [isCut] because it became too long.
class BuiltInAnswered extends BuiltInEvent {
  BuiltInAnswered({
    required this.id,
    required this.calls,
    required this.isCut,
    this.inputTokens,
    this.outputTokens,
    this.speed,
  });

  String id;
  List<BuiltInCall> calls;
  bool isCut;
  int? inputTokens;
  int? outputTokens;

  /// Only of open models.
  OpenModelSpeed? speed;
}

/// How fast an answer came.
class OpenModelSpeed {
  OpenModelSpeed({
    required this.loadMs,
    required this.firstMs,
    required this.readPerSecond,
    required this.writtenPerSecond,
  });

  /// To bring the model into memory. Zero when it was there.
  int loadMs;

  /// From the question to the first word, with the model in memory.
  int firstMs;

  /// Tokens.
  double readPerSecond;
  double writtenPerSecond;
}

class BuiltInFailed extends BuiltInEvent {
  BuiltInFailed(this.id, this.failure, this.message, this.retryAfterMs);

  String id;
  BuiltInFailure failure;

  /// For the log.
  String message;
  int? retryAfterMs;
}

/// How much of the model is here, from 0 to 1. Null when nobody knows the
/// whole.
class BuiltInDownloading extends BuiltInEvent {
  BuiltInDownloading(this.done);

  double? done;
}
