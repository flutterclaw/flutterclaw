import 'package:fc_client/fc_client.dart' show Live;

export 'package:fc_client/fc_client.dart' show Live;

/// The Linux environment in which agents of this phone run commands. It is
/// downloaded when the user wants it. iOS does not allow one.
abstract interface class LinuxHome {
  Live<LinuxState> get state;

  /// Downloads and unpacks it. Follow [state]; throws a `Trouble`.
  Future<void> install();
  void cancelInstall();

  /// With everything the agents have installed. Their own files stay.
  Future<void> remove();
}

sealed class LinuxState {
  const LinuxState();
}

final class LinuxUnsupported extends LinuxState {
  const LinuxUnsupported({this.isLeftOut = false});

  /// This edition of the app comes without it, whatever the phone could do.
  final bool isLeftOut;
}

final class LinuxMissing extends LinuxState {
  const LinuxMissing({required this.downloadBytes});

  final int downloadBytes;
}

final class LinuxInstalling extends LinuxState {
  const LinuxInstalling(this.done);

  /// From 0 to 1.
  final double done;
}

final class LinuxReady extends LinuxState {
  const LinuxReady({required this.version, this.bytes});

  /// "Alpine 3.25".
  final String version;
  final int? bytes;
}

final class LinuxBroken extends LinuxState {
  const LinuxBroken(this.detail);

  final String detail;
}
