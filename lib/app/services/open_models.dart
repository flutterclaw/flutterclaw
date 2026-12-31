import 'package:fc_client/fc_client.dart' show Live;

import 'own_recognition.dart' show DownloadTrouble;

export 'package:fc_client/fc_client.dart' show Live;

export 'own_recognition.dart' show DownloadTrouble;

/// Open models that the app runs itself, once the user has downloaded them. The
/// agents reach them like any other model; here is what the user does to have
/// them.
abstract interface class OpenModels {
  /// Those that this phone has the memory for, the cleverest first.
  Live<List<OpenModelView>> get all;

  /// Downloads a model, or the rest of it. Ends when that is over, however it
  /// went: the state tells.
  Future<void> fetch(String id);

  /// Stops the download. What is here stays, for the next time.
  void pause(String id);

  /// Deletes the model, or what is here of it.
  Future<void> delete(String id);

  /// Has it write a few lines, to compare it with others. Throws a `Trouble`.
  Future<OpenModelPace> measure(String id);
}

final class OpenModelView {
  const OpenModelView({
    required this.id,
    required this.name,
    required this.maker,
    required this.bytes,
    required this.state,
  });

  /// `ModelRef.model` of the provider `downloaded`.
  final String id;
  final String name;

  /// The company that has made it.
  final String maker;

  /// Of the download.
  final int bytes;
  final OpenModelState state;
}

sealed class OpenModelState {
  const OpenModelState();
}

/// It is not here, or only a part of it.
final class OpenModelMissing extends OpenModelState {
  const OpenModelMissing({this.done = 0, this.trouble});

  /// From 0 to 1.
  final double done;

  /// Why the last download has not come to its end.
  final DownloadTrouble? trouble;
}

final class OpenModelLoading extends OpenModelState {
  const OpenModelLoading(this.done);

  /// From 0 to 1.
  final double done;
}

/// All of it is here, and is compared with what its maker has published.
final class OpenModelChecking extends OpenModelState {
  const OpenModelChecking();
}

final class OpenModelReady extends OpenModelState {
  const OpenModelReady();
}

/// How fast a model writes on this phone.
final class OpenModelPace {
  const OpenModelPace({
    required this.loading,
    required this.first,
    required this.tokensPerSecond,
  });

  /// To bring it into memory. Zero when it was there.
  final Duration loading;

  /// Until the first word, once it is in memory.
  final Duration first;
  final double tokensPerSecond;
}
