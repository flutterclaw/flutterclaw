import 'package:fc_core/fc_core.dart';

import '../api/chat.dart';
import '../api/chat_handle.dart';
import '../api/files.dart';
import '../api/timeline.dart';
import '../api/trouble.dart';
import '../ports/outbox.dart';

/// A message in the outbox, with everything that is needed to go on with it
/// after a restart.
final class Parcel {
  Parcel({
    required this.id,
    required this.text,
    required this.mode,
    required this.createdAt,
    required this.wantedAt,
    required this.files,
    this.isShared = false,
    this.mayHaveLeft = false,
    this.trouble,
    this.agreedTo,
  });

  final String id;
  final String text;
  final SendMode mode;

  /// See [ChatMessage.isShared].
  final bool isShared;
  final DateTime createdAt;

  /// When the user last wanted it to be sent.
  DateTime wantedAt;
  final List<ParcelFile> files;

  /// It was handed over, and nobody knows whether it arrived.
  bool mayHaveLeft;

  /// Why it is not sent any more. Null while it is.
  Trouble? trouble;

  /// A question of the machine that the user answered with yes, by sending the
  /// message once more.
  String? agreedTo;

  /// It is on disk. Only false when the disk is full.
  bool isSaved = true;

  /// It arrived or was taken back.
  bool isGone = false;

  /// Of the files, between 0 and 1.
  double? progress;

  /// Stops what is done for this message at the moment.
  CancelToken? work;

  /// Completes when copies of the files are kept.
  Future<void>? keeping;

  Outgoing? _shown;

  /// How the message looks from outside. The same object as long as nothing
  /// changed.
  Outgoing show(ChatRef chat, SendState state) {
    final shown = _shown;
    if (shown != null && shown.chat == chat && _isSame(shown.state, state)) {
      return shown;
    }
    return _shown = Outgoing(
      id: id,
      chat: chat,
      message:
          shown?.message ??
          ChatMessage(
            text: text,
            files: [for (final f in files) f.file],
            isShared: isShared,
          ),
      mode: mode,
      createdAt: createdAt,
      state: state,
    );
  }

  static bool _isSame(SendState a, SendState b) => switch ((a, b)) {
    (Sending(progress: final x), Sending(progress: final y)) => x == y,
    (final NotSent x, final NotSent y) =>
      x.trouble == y.trouble && x.mayHaveArrived == y.mayHaveArrived,
    _ => a.runtimeType == b.runtimeType,
  };
}

/// A file of a [Parcel].
final class ParcelFile {
  ParcelFile(this.file, {this.copy, this.receipt});

  /// As the user chose it, or the copy after a restart.
  final ChatFile file;

  /// Name of the copy in the directory of the outbox.
  String? copy;

  /// What the machine returned for it.
  JsonMap? receipt;
}

/// A chat that began on this phone.
final class Birth {
  Birth({
    required this.temporary,
    required this.requestId,
    this.chatId,
    this.hasArrived = false,
  });

  final ChatRef temporary;
  final String requestId;

  /// The id the machine gave it.
  String? chatId;

  /// Its first message is on the machine.
  bool hasArrived;

  ChatRef get ref => chatId == null
      ? temporary
      : ChatRef(
          machineId: temporary.machineId,
          agentId: temporary.agentId,
          chatId: chatId!,
        );
}
