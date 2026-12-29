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
        return PageChanged(
          url,
          every: every,
          text: text,
          isHome: json.flag('home'),
        );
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
      case final event && ('arrive' || 'leave' || 'both'):
        final latitude = json.number('latitude');
        final longitude = json.number('longitude');
        if (latitude == null || longitude == null) return null;
        return PlaceCrossed(
          name: _textOf(json.str('name')) ?? '',
          latitude: latitude,
          longitude: longitude,
          radius: json.number('radius') ?? defaultRadius,
          move: PlaceMove.values.byName(event!),
        );
      case 'after':
        final job = _textOf(json.str('job_id'));
        return job == null ? null : RoutineEnded(job);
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
  static const Duration fastestPace = Duration(minutes: 5);

  /// The fastest pace while the phone saves its battery.
  static const Duration savingPace = Duration(minutes: 15);

  /// In meters. The phone cannot tell smaller places apart, and near the
  /// smallest one it is often late.
  static const double defaultRadius = 200;
  static const double smallestRadius = 50;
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
    this.isHome = false,
  });

  final Uri url;

  /// Whether the user agreed that this routine opens [url] although it is in
  /// their own network. That is for this address alone.
  final bool isHome;

  @override
  JsonMap toJson() => withoutNulls({
    'event': 'page',
    'url': '$url',
    'minutes': every.inMinutes,
    'text': text,
    'home': isHome ? true : null,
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

/// Which way over the border of a place counts. The names are those in the JSON.
enum PlaceMove {
  arrive,
  leave,
  both;

  /// Whether coming ([isInside]) or going counts.
  bool counts({required bool isInside}) => switch (this) {
    arrive => isInside,
    leave => !isInside,
    both => true,
  };
}

/// The phone came to a place or left it.
final class PlaceCrossed extends CronTrigger {
  const PlaceCrossed({
    required this.name,
    required this.latitude,
    required this.longitude,
    this.radius = CronTrigger.defaultRadius,
    this.move = PlaceMove.arrive,
  });

  /// What the user calls it. May be empty.
  final String name;
  final double latitude;
  final double longitude;

  /// In meters.
  final double radius;
  final PlaceMove move;

  @override
  JsonMap toJson() => {
    'event': move.name,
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

/// A run of another routine of the same agent ended well. This one gets its
/// answer.
final class RoutineEnded extends CronTrigger {
  const RoutineEnded(this.jobId);

  final String jobId;

  @override
  JsonMap toJson() => {'event': 'after', 'job_id': jobId};
}
