/// The field `trigger` of a job, which only the gateway of this app has.
library;

import 'package:fc_core/fc_core.dart';

import '../../api/routine_triggers.dart';

/// Null for a trigger this app does not know, or one that is not complete.
RoutineTrigger? triggerOf(JsonMap json) {
  final every = Duration(minutes: json.integer('minutes') ?? 60);
  final text = json.text('text');
  switch (json.str('event')) {
    case 'page':
      final url = json.text('url');
      return url == null
          ? null
          : PageChanges(
              url,
              every: every,
              text: text,
              isHome: json.flag('home'),
            );
    case 'file':
      final path = json.text('path');
      return path == null ? null : FileChanges(path, every: every, text: text);
    case 'mail':
      return MailComes(
        account: json.text('account'),
        from: json.text('from'),
        every: every,
        text: text,
      );
    case 'webhook':
      return const WebhookCalls();
    case 'message':
      return MessageComes(
        channel: json.text('channel'),
        chat: json.text('chat'),
        text: text,
      );
    case final event && ('arrive' || 'leave' || 'both'):
      final latitude = json.number('latitude');
      final longitude = json.number('longitude');
      final radius = json.number('radius');
      if (latitude == null || longitude == null || radius == null) return null;
      return PlaceCrosses(
        name: json.str('name') ?? '',
        latitude: latitude.toDouble(),
        longitude: longitude.toDouble(),
        radius: radius.toDouble(),
        way: PlaceWay.values.byName(event!),
      );
    case 'charger':
      return const ChargingBegins();
    case 'after':
      final id = json.text('job_id');
      return id == null ? null : RoutineEnds(id, name: json.text('job_name'));
    default:
      return null;
  }
}

JsonMap triggerFields(RoutineTrigger trigger) => switch (trigger) {
  PageChanges(:final url, :final every, :final text, :final isHome) => {
    'event': 'page',
    'url': url,
    'minutes': every.inMinutes,
    'text': ?text,
    if (isHome) 'home': true,
  },
  FileChanges(:final path, :final every, :final text) => {
    'event': 'file',
    'path': path,
    'minutes': every.inMinutes,
    'text': ?text,
  },
  MailComes(:final account, :final from, :final every, :final text) => {
    'event': 'mail',
    'account': ?account,
    'from': ?from,
    'minutes': every.inMinutes,
    'text': ?text,
  },
  WebhookCalls() => {'event': 'webhook'},
  MessageComes(:final channel, :final chat, :final text) => {
    'event': 'message',
    'channel': ?channel,
    'chat': ?chat,
    'text': ?text,
  },
  PlaceCrosses() => {
    'event': trigger.way.name,
    'name': trigger.name,
    'latitude': trigger.latitude,
    'longitude': trigger.longitude,
    'radius': trigger.radius,
  },
  ChargingBegins() => {'event': 'charger'},
  RoutineEnds(:final routineId) => {'event': 'after', 'job_id': routineId},
};

TriggerNews? triggerNewsOf(JsonMap? json) => json == null
    ? null
    : TriggerNews(
        lookedAt: _time(json, 'looked_at'),
        changedAt: _time(json, 'changed_at'),
        problem: json.text('problem'),
        hasKey: json.flag('has_key'),
      );

DateTime? _time(JsonMap json, String key) =>
    DateTime.tryParse(json.text(key) ?? '')?.toUtc();
