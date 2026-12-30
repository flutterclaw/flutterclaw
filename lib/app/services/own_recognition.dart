import 'package:fc_client/fc_client.dart' show Live;
import 'package:fc_core/fc_core.dart' show CancelToken;

export 'package:fc_client/fc_client.dart' show Live;

/// TinyASR, which turns speech into text inside the app. The user turns it on,
/// and only then its model for the language they speak is downloaded.
abstract interface class OwnRecognition {
  Live<OwnRecognitionState> get state;

  /// Downloads what is missing. Until everything is there, and after a failure,
  /// the recognition of the system goes on.
  Future<void> turnOn();

  /// Deletes what was downloaded.
  Future<void> turnOff();
}

/// What is said in the recording at `path`. Null when it cannot tell.
typedef OwnTranscriber = Future<String?> Function(
  String path, {
  String? language,
  CancelToken? cancel,
});

sealed class OwnRecognitionState {
  const OwnRecognitionState();

  bool get isOn => false;
}

/// This phone cannot run it.
final class OwnRecognitionImpossible extends OwnRecognitionState {
  const OwnRecognitionImpossible();
}

final class OwnRecognitionOff extends OwnRecognitionState {
  const OwnRecognitionOff(this.bytes);

  /// Of the download. Null when it does not know the language of the user.
  final int? bytes;
}

/// It is on and knows the language of the user.
final class OwnRecognitionReady extends OwnRecognitionState {
  const OwnRecognitionReady();

  @override
  bool get isOn => true;
}

final class OwnRecognitionLoading extends OwnRecognitionState {
  const OwnRecognitionLoading(this.done);

  /// From 0 to 1.
  final double done;

  @override
  bool get isOn => true;
}

enum DownloadTrouble {
  /// The network, or whoever has the files.
  connection,

  /// The phone is full.
  noSpace,
}

/// It is on, but the user has chosen another language since, or the download
/// has failed.
final class OwnRecognitionMissing extends OwnRecognitionState {
  const OwnRecognitionMissing(this.bytes, {this.trouble});

  /// Null when it does not know the language.
  final int? bytes;
  final DownloadTrouble? trouble;

  @override
  bool get isOn => true;
}
