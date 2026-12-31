import 'package:fc_client/fc_client.dart' show Live;
import 'package:fc_llm/fc_llm.dart' show PhoneModelState;

export 'package:fc_client/fc_client.dart' show Live;
export 'package:fc_llm/fc_llm.dart' show PhoneModelReadiness, PhoneModelState;

/// The AI that the maker of the phone has built in: Apple Intelligence or Gemini
/// Nano. The agents reach it like any other model; here is what the user does to
/// have it.
abstract interface class BuiltInAi {
  /// Null on a phone without one.
  Live<PhoneModelState?> get model;

  /// The download that the user has started. Null while there is none.
  Live<BuiltInDownload?> get download;

  /// Has the system download it. Follow [download]; throws a `Trouble`.
  Future<void> install();

  /// Asks the system again, which does not tell when something changes.
  Future<void> review();
}

/// How far a download is.
final class BuiltInDownload {
  const BuiltInDownload(this.done);

  /// From 0 to 1. Null while its size is not known.
  final double? done;
}
