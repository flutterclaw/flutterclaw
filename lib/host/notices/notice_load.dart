import 'dart:convert';

import 'package:fc_client/fc_client.dart' show ChatRef;
import 'package:flutter/foundation.dart' show immutable;

import '../../app/navigation/place.dart';

/// What a notification carries, so that its buttons still work in a process
/// that never saw it.
@immutable
final class NoticeLoad {
  const NoticeLoad({
    required this.place,
    this.chat,
    this.machineId,
    this.askId,
    this.lendingId,
    this.run,
  });

  /// Reads what [encode] wrote. Anything else opens the inbox: it was written
  /// by another version of the app.
  factory NoticeLoad.decode(String text) {
    try {
      if (jsonDecode(text) case final Map<String, Object?> json) {
        final uri = switch (json['to']) {
          final String to => Uri.tryParse(to),
          _ => null,
        };
        return NoticeLoad(
          place: uri == null ? inbox : Place.fromUri(uri),
          chat: switch (json['chat']) {
            [final String machine, final String agent, final String chat] =>
              ChatRef(machineId: machine, agentId: agent, chatId: chat),
            _ => null,
          },
          machineId: _text(json['machine']),
          askId: _text(json['ask']),
          lendingId: _text(json['lending']),
          run: _text(json['run']),
        );
      }
    } on FormatException {
      // Falls through to the inbox.
    }
    return const NoticeLoad(place: inbox);
  }

  static const Place inbox = Place(destination: Destination.inbox);

  static Place placeOfChat(ChatRef chat) => Place(
    trails: {
      Destination.chats: [ChatSpot(chat)],
    },
  );

  final Place place;

  /// Where a typed answer goes, and what *Stop* stops.
  final ChatRef? chat;

  /// The machine of [askId].
  final String? machineId;
  final String? askId;
  final String? lendingId;

  /// The process that showed it. Requests of other machines are numbered from
  /// one again in every process.
  final String? run;

  String encode() => jsonEncode({
    'to': '${place.toUri()}',
    if (chat case final chat?)
      'chat': [chat.machineId, chat.agentId, chat.chatId],
    'machine': ?machineId,
    'ask': ?askId,
    'lending': ?lendingId,
    'run': ?run,
  });

  static String? _text(Object? value) => value is String ? value : null;
}
