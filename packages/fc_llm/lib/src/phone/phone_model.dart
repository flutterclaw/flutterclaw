import 'package:meta/meta.dart';

import '../model/content.dart';
import '../model/error.dart';
import '../model/request.dart';

/// Whether a model that works on the phone itself can answer.
enum PhoneModelReadiness {
  ready,

  /// The phone can have it, once the user has it downloaded.
  missing,

  /// The phone is getting it.
  loading,

  /// The user has not turned it on in the settings of the phone.
  off,
}

/// A model that works on the phone, as it is now: the one its maker has built in,
/// such as Apple Intelligence or Gemini Nano, or an open one that the user can
/// download.
@immutable
final class PhoneModelState {
  const PhoneModelState({
    required this.id,
    required this.name,
    required this.readiness,
    required this.contextWindow,
    this.takesTools = true,
    this.seesImages = false,
    this.provider = phoneProviderId,
  });

  /// Name of the model in a [ModelRef], such as `gemini-nano`.
  final String id;

  /// What its maker calls it.
  final String name;
  final PhoneModelReadiness readiness;

  /// Tokens it can read and write in one call. Only a few thousand.
  final int contextWindow;
  final bool takesTools;

  /// Whether it can look at pictures, those of [pictureTypes].
  final bool seesImages;

  /// The formats its engine can open.
  static const Set<String> pictureTypes = {'image/jpeg', 'image/png'};

  /// [phoneProviderId] or [downloadedProviderId].
  final String provider;

  ModelRef get ref => ModelRef(provider, id);

  @override
  bool operator ==(Object other) =>
      other is PhoneModelState &&
      other.id == id &&
      other.name == name &&
      other.readiness == readiness &&
      other.contextWindow == contextWindow &&
      other.takesTools == takesTools &&
      other.seesImages == seesImages &&
      other.provider == provider;

  @override
  int get hashCode => Object.hash(
    id,
    name,
    readiness,
    contextWindow,
    takesTools,
    seesImages,
    provider,
  );

  @override
  String toString() => 'PhoneModelState($id, ${readiness.name})';
}

/// [ProviderInfo.id] of the phone itself.
const String phoneProviderId = 'phone';

/// [ProviderInfo.id] of the open models that the app runs itself, once the user
/// has downloaded them.
const String downloadedProviderId = 'downloaded';

/// Whether the models of [providerId] work on the phone, without a connection.
bool isOnPhone(String providerId) =>
    providerId == phoneProviderId || providerId == downloadedProviderId;

/// The models of the phone. Everything it is given crosses to another isolate and
/// to native code, so it is plain data.
abstract interface class PhoneModel {
  /// The one its maker has built in. Null on a phone without one. Reading it
  /// costs nothing.
  PhoneModelState? get state;

  /// The open ones that this phone is able to run, whether they are here or not.
  List<PhoneModelState> get downloadable;

  /// Text as it is written, and one [PhoneModelEnd] at the end, or an
  /// [LlmException]. Cancelling the subscription stops the model.
  ///
  /// Asks again whether there is a model when it does not seem ready.
  /// The model runs no tool: what it asks for is in [PhoneModelEnd.calls].
  Stream<PhoneModelEvent> answer(PhoneModelRequest request);
}

extension PhoneModels on PhoneModel {
  /// Null when the phone does not have the model [ref]. A built-in one is what
  /// this phone has, whatever it was called on the phone that the settings come
  /// from.
  PhoneModelState? stateOf(ModelRef ref) => ref.provider == phoneProviderId
      ? state
      : downloadable.where((model) => model.ref == ref).firstOrNull;
}

/// A phone, or a computer, without a model of its own.
final class NoPhoneModel implements PhoneModel {
  const NoPhoneModel();

  @override
  PhoneModelState? get state => null;

  @override
  List<PhoneModelState> get downloadable => const [];

  @override
  Stream<PhoneModelEvent> answer(PhoneModelRequest request) =>
      Stream.error(phoneModelTrouble(null)!);
}

@immutable
final class PhoneModelRequest {
  const PhoneModelRequest({
    required this.model,
    required this.system,
    required this.turns,
    this.tools = const [],
    this.temperature,
    this.maxOutputTokens,
  });

  final ModelRef model;
  final String system;

  /// Ends with what the user said or with what a tool returned.
  final List<PhoneModelTurn> turns;
  final List<PhoneModelTool> tools;
  final double? temperature;
  final int? maxOutputTokens;
}

/// One message.
@immutable
final class PhoneModelTurn {
  const PhoneModelTurn(
    this.role,
    this.text, {
    this.calls = const [],
    this.callId,
    this.toolName,
    this.images = const [],
  });

  final LlmRole role;
  final String text;

  /// What the model asked for, only in its own messages.
  final List<PhoneModelCall> calls;

  /// Which call it is the result of, only in results.
  final String? callId;
  final String? toolName;

  /// Files of the pictures that the user sent with it, for a model that sees.
  final List<String> images;
}

@immutable
final class PhoneModelCall {
  const PhoneModelCall({
    required this.id,
    required this.name,
    required this.argumentsJson,
  });

  /// Empty when the model gives none.
  final String id;
  final String name;
  final String argumentsJson;
}

@immutable
final class PhoneModelTool {
  const PhoneModelTool({
    required this.name,
    required this.description,
    required this.parametersJson,
  });

  final String name;
  final String description;

  /// JSON schema of an object.
  final String parametersJson;
}

@immutable
sealed class PhoneModelEvent {
  const PhoneModelEvent();
}

/// The next piece of the answer.
final class PhoneModelText extends PhoneModelEvent {
  const PhoneModelText(this.text);

  final String text;
}

/// The answer is complete.
final class PhoneModelEnd extends PhoneModelEvent {
  const PhoneModelEnd({
    this.calls = const [],
    this.isCut = false,
    this.inputTokens = 0,
    this.outputTokens = 0,
  });

  final List<PhoneModelCall> calls;

  /// Whether it ended because it became too long.
  final bool isCut;

  /// 0 when the phone does not count.
  final int inputTokens;
  final int outputTokens;
}

/// [LlmException.code] when the phone has no model of its own.
const String phoneModelNoneCode = 'phone_model_none';

/// [LlmException.code] when the user has to turn the model on in the settings of
/// the phone.
const String phoneModelOffCode = 'phone_model_off';

/// [LlmException.code] when the model has to be downloaded first.
const String phoneModelMissingCode = 'phone_model_missing';

/// [LlmException.code] while the phone downloads the model.
const String phoneModelLoadingCode = 'phone_model_loading';

/// [LlmException.code] when the model only answers while the app is on the
/// screen, and it is not.
const String phoneModelBackgroundCode = 'phone_model_background';

/// [LlmException.code] when the model does not speak the language of the chat.
const String phoneModelLanguageCode = 'phone_model_language';

/// Why a model in [state] cannot answer, or null when it can.
LlmException? phoneModelTrouble(
  PhoneModelState? state, {
  String provider = phoneProviderId,
}) {
  final (code, message) = switch (state?.readiness) {
    PhoneModelReadiness.ready => (null, ''),
    null => (phoneModelNoneCode, 'This phone does not have the model.'),
    PhoneModelReadiness.off => (
      phoneModelOffCode,
      '${state!.name} is turned off in the settings of the phone.',
    ),
    PhoneModelReadiness.missing => (
      phoneModelMissingCode,
      '${state!.name} is not downloaded yet.',
    ),
    PhoneModelReadiness.loading => (
      phoneModelLoadingCode,
      'The phone is still getting ${state!.name}.',
    ),
  };
  return code == null
      ? null
      : LlmException(
          LlmFailure.notConfigured,
          message,
          provider: state?.provider ?? provider,
          model: state?.id,
          code: code,
        );
}
