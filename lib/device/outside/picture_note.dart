import 'dart:convert';

import 'package:fc_client/fc_client.dart' show ChatRef;

import '../../app/state/preferences.dart';

/// For which chat the user is taking or choosing pictures at the moment. It is
/// on the disk, because Android may end the app while the camera is open and
/// hand the picture to the next process.
final class PictureNote {
  PictureNote(Preferences preferences) : _note = preferences.text(setting);

  static const String setting = 'outside.pictures_for';

  final Preference<String?> _note;

  /// How often somebody was sent to pick something in this process.
  int _picks = 0;
  int get picks => _picks;

  /// Null when there is none.
  ChatRef? get chat {
    try {
      return switch (jsonDecode(_note.value ?? 'null')) {
        [final String machine, final String agent, final String chat] =>
          ChatRef(machineId: machine, agentId: agent, chatId: chat),
        _ => null,
      };
    } on FormatException {
      return null;
    }
  }

  /// [pick] is for [chat], or for something else that does not outlive the app.
  Future<T> during<T>(ChatRef? chat, Future<T> Function() pick) async {
    final round = ++_picks;
    _note.value = chat == null
        ? null
        : jsonEncode([chat.machineId, chat.agentId, chat.chatId]);
    try {
      return await pick();
    } finally {
      if (round == _picks) clear();
    }
  }

  void clear() => _note.value = null;
}
