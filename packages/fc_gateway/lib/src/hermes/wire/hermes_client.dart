import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import '../../auth/client_record.dart';
import 'client_sessions.dart';

/// How a client names itself. It grants nothing.
@immutable
final class ClientLabel {
  const ClientLabel({required this.name, this.version, this.kind});

  final String name;
  final String? version;

  /// `desktop`, `webapp`, `tui`, `cli` or `mobile`. Null for any other.
  final String? kind;

  JsonMap toJson() => {'name': name, 'version': ?version, 'kind': ?kind};

  @override
  bool operator ==(Object other) =>
      other is ClientLabel &&
      other.name == name &&
      other.version == version &&
      other.kind == kind;

  @override
  int get hashCode => Object.hash(name, version, kind);
}

/// The connection a request came over, as far as methods need to know it.
abstract interface class HermesClient {
  /// Longer than a busy client needs to get to an answer, and too short for a
  /// person to notice.
  static const Duration readingTime = Duration(milliseconds: 60);

  /// As it is now: the owner can change what a client may do at any time.
  Caller get caller;

  /// Null until the client introduced itself.
  ClientLabel? get label;

  /// Whether the client may take the turn that a refused control names for the
  /// one it shows. Older builds of Hermes Desktop do, and then ignore the real
  /// start of that turn, so they do not hear of it.
  bool get misreadsTurns;

  /// Whether the client resumed the session on this connection. Only then it
  /// gets its events and may act on it.
  bool isAttached(String sessionId);

  /// The sessions the client has open.
  ClientSessions get sessions;

  /// Whether the client names the files of a prompt itself. For the others,
  /// uploaded files go with the next prompt.
  bool get namesFiles;

  /// Takes what the client says about itself. Null leaves a fact as it is.
  void declare({
    ClientLabel? label,
    bool? takesRequests,
    bool? namesFiles,
    bool? isLocalDesktop,
    bool? readsTurnsOfRefusals,
  });

  /// Holds back what follows for [readingTime], so that the client has dealt
  /// with the answer it just got before it hears more.
  void letItRead();
}
