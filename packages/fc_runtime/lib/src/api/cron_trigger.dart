import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

/// What has to happen for a routine to run.
@immutable
sealed class CronTrigger {
  const CronTrigger();

  /// Reads the JSON form that is stored and sent to clients. Null when it is
  /// not one this version knows or something is missing.
  static CronTrigger? tryParse(JsonMap json) {
    final text = _textOf(json.str('text'));
    final minutes = json.containsKey('minutes')
        ? json.integer('minutes')
        : defaultPace.inMinutes;
    final every = minutes == null || minutes < 1
        ? null
        : Duration(minutes: minutes);
    switch (json.str('event')) {
      case 'page':
        final url = Uri.tryParse(json.str('url') ?? '');
        if (url == null || url.host.isEmpty || every == null) return null;
        return PageChanged(url, every: every, text: text);
      case 'file':
        final path = _textOf(json.str('path'));
        if (path == null || every == null) return null;
        return FileChanged(path, every: every, text: text);
      case 'mail':
        if (every == null) return null;
        return MailCame(
          account: _textOf(json.str('account')),
          from: _textOf(json.str('from')),
          every: every,
          text: text,
        );
      case 'webhook':
        return const WebhookCame();
      case 'message':
        return MessageCame(
          channel: _textOf(json.str('channel')),
          chat: _textOf(json.str('chat')),
          text: text,
        );
      case final event && ('arrive' || 'leave'):
        final latitude = json.number('latitude');
        final longitude = json.number('longitude');
        if (latitude == null || longitude == null) return null;
        return PlaceCrossed(
          name: _textOf(json.str('name')) ?? '',
          latitude: latitude,
          longitude: longitude,
          radius: json.number('radius') ?? defaultRadius,
          isLeaving: event == 'leave',
        );
      case 'charger':
        return const ChargerConnected();
      default:
        return null;
    }
  }

  static String? _textOf(String? text) {
    final trimmed = text?.trim() ?? '';
    return trimmed.isEmpty ? null : trimmed;
  }

  /// How often to look when nobody says it.
  static const Duration defaultPace = Duration(hours: 1);

  /// The fastest pace. Each look wakes the phone, and a page may also cost data.
  static const Duration fastestPace = Duration(minutes: 15);

  /// In meters. The phone cannot tell smaller places apart.
  static const double defaultRadius = 200;
  static const double smallestRadius = 100;
  static const double largestRadius = 50000;

  JsonMap toJson();
}

/// Something only looking again can tell. The phone looks and compares by
/// itself; a model is asked when there is a difference.
sealed class LooksAgain extends CronTrigger {
  const LooksAgain({required this.every, this.text});

  final Duration every;

  /// Only new lines with this text in them count. Null counts every change.
  final String? text;
}

/// The readable text of a web page changed.
final class PageChanged extends LooksAgain {
  const PageChanged(
    this.url, {
    super.every = CronTrigger.defaultPace,
    super.text,
  });

  final Uri url;

  @override
  JsonMap toJson() => withoutNulls({
    'event': 'page',
    'url': '$url',
    'minutes': every.inMinutes,
    'text': text,
  });
}

/// A file in the workspace of the agent changed, came or went.
final class FileChanged extends LooksAgain {
  const FileChanged(
    this.path, {
    super.every = CronTrigger.defaultPace,
    super.text,
  });

  final String path;

  @override
  JsonMap toJson() => withoutNulls({
    'event': 'file',
    'path': path,
    'minutes': every.inMinutes,
    'text': text,
  });
}

/// An email came to the inbox of the owner.
final class MailCame extends LooksAgain {
  const MailCame({
    this.account,
    this.from,
    super.every = CronTrigger.defaultPace,
    super.text,
  });

  /// The address of the account. Null means the first one.
  final String? account;

  /// A part of the name or address of whoever wrote it. Null means anybody.
  ///
  /// The [text] has to be in the subject.
  final String? from;

  @override
  JsonMap toJson() => withoutNulls({
    'event': 'mail',
    'account': account,
    'from': from,
    'minutes': every.inMinutes,
    'text': text,
  });
}

/// A program sent something to the address of this routine.
final class WebhookCame extends CronTrigger {
  const WebhookCame();

  @override
  JsonMap toJson() => const {'event': 'webhook'};
}

/// Somebody who may write to an agent wrote something in a messenger.
final class MessageCame extends CronTrigger {
  const MessageCame({this.channel, this.chat, this.text});

  /// Id of the messenger, such as `telegram`. Null means any.
  final String? channel;

  /// Id of the conversation in that messenger. Null means any.
  final String? chat;

  /// What the message must contain, in any capitals. Null means every message.
  final String? text;

  @override
  JsonMap toJson() => withoutNulls({
    'event': 'message',
    'channel': channel,
    'chat': chat,
    'text': text,
  });
}

/// The phone came to a place or left it.
final class PlaceCrossed extends CronTrigger {
  const PlaceCrossed({
    required this.name,
    required this.latitude,
    required this.longitude,
    this.radius = CronTrigger.defaultRadius,
    this.isLeaving = false,
  });

  /// What the user calls it. May be empty.
  final String name;
  final double latitude;
  final double longitude;

  /// In meters.
  final double radius;
  final bool isLeaving;

  @override
  JsonMap toJson() => {
    'event': isLeaving ? 'leave' : 'arrive',
    'name': name,
    'latitude': latitude,
    'longitude': longitude,
    'radius': radius,
  };
}

/// The phone began to charge.
final class ChargerConnected extends CronTrigger {
  const ChargerConnected();

  @override
  JsonMap toJson() => const {'event': 'charger'};
}

/// A message in a messenger, for [MessageCame].
@immutable
final class ChatMessage {
  const ChatMessage({
    required this.channel,
    required this.chat,
    required this.id,
    required this.text,
    this.sender = '',
    this.chatName = '',
  });

  final String channel;
  final String chat;

  /// Of the message, unique in its conversation.
  final String id;
  final String text;
  final String sender;
  final String chatName;
}

/// What became of something that was sent to the address of a routine.
enum HookAnswer {
  /// It is stored, and the routine runs in a moment.
  accepted,

  /// There is no such routine, or the key is not its key.
  refused,

  /// The routine is paused, or routines are turned off.
  off,

  /// Too much is waiting already.
  full,
}

/// What a trigger found the last times.
@immutable
final class TriggerState {
  const TriggerState({
    this.lookedAt,
    this.changedAt,
    this.problem,
    this.hasHookKey = false,
  });

  /// When the phone looked last.
  final DateTime? lookedAt;

  /// When something happened last.
  final DateTime? changedAt;

  /// Why nothing can be noticed at the moment, in words for the user.
  final String? problem;

  /// Whether a webhook has a key. Without one nothing can come in.
  final bool hasHookKey;
}

/// What makes routines start by themselves apart from the time.
abstract interface class CronTriggers {
  TriggerState stateOf(String jobId);

  /// Makes a key for the webhook of a routine; the one before stops working.
  /// The key is returned this one time and can be read nowhere afterwards.
  Future<String> renewHookKey(String jobId);

  /// Whether [key] opens the webhook of [jobId], to ask before anything that
  /// was sent is read.
  bool isHookKey(String jobId, String key);

  /// Takes what a program sent to the webhook of [jobId]. It is on disk when
  /// this returns. The same [eventId] counts once.
  HookAnswer receiveHook(
    String jobId, {
    required String key,
    required String body,
    String? eventId,
  });

  /// Tells of a [message] of somebody who may write to an agent. Costs nothing
  /// when no routine waits for one.
  void messageCame(ChatMessage message);
}
