import 'package:fc_core/fc_core.dart';

import '../api/cron.dart';
import '../api/refusal.dart';
import '../services/cron/trigger_rules.dart';
import '../tools/net/address_guard.dart';

/// A scheduled task of version 1, and [now] the routine it became.
final class LegacyJob {
  const LegacyJob({required this.id, required this.task, required this.now});

  final String id;
  final String task;
  final CronJob now;
}

/// A watcher or a place of version 1: what noted that something happened.
final class LegacySourceOfEvents {
  LegacySourceOfEvents._(
    JsonMap json, {
    required this.kind,
    required this.trigger,
    required this.payload,
    this.isFile = false,
  }) : id = json.text('id') ?? kind,
       name = json.text('name') ?? kind,
       isOn = json.boolean('enabled') ?? true;

  /// [workspace] is where the files of the agent were.
  factory LegacySourceOfEvents.watcher(JsonMap json, String workspace) {
    final target = json.text('target') ?? '';
    final isFile = json.str('type') == 'file';
    final minutes = json.integer('interval_minutes') ?? 60;
    final fastest = CronTrigger.fastestPace.inMinutes;
    final every = Duration(minutes: minutes.clamp(fastest, 366 * 24 * 60));
    final CronTrigger? trigger;
    if (isFile) {
      final path = _inWorkspace(target, workspace);
      trigger = path == null ? null : FileChanged(path, every: every);
    } else {
      final url = Uri.tryParse(target);
      trigger = url == null
          ? null
          : _checkedTrigger(
              PageChanged(
                url.removeFragment(),
                every: every,
                isHome: isAtHome(url),
              ),
            );
    }
    return LegacySourceOfEvents._(
      json,
      kind: 'watcher',
      trigger: trigger,
      isFile: isFile,
      payload: {
        'watcher_id': json.text('id') ?? '',
        'watcher_name': json.text('name') ?? '',
        'type': isFile ? 'file' : 'url',
        'target': target,
      },
    );
  }

  factory LegacySourceOfEvents.fence(JsonMap json) {
    final latitude = json.number('latitude');
    final longitude = json.number('longitude');
    final radius = json.number('radius_meters') ?? CronTrigger.defaultRadius;
    final name = json.text('name') ?? '';
    return LegacySourceOfEvents._(
      json,
      kind: 'geofence',
      trigger: latitude == null || longitude == null || radius.isNaN
          ? null
          : _checkedTrigger(
              PlaceCrossed(
                name: name.length > 100 ? name.substring(0, 100) : name,
                latitude: latitude,
                longitude: longitude,
                radius: radius.clamp(
                  CronTrigger.smallestRadius,
                  CronTrigger.largestRadius,
                ),
                move: PlaceMove.both,
              ),
            ),
      payload: {'fence_id': json.text('id') ?? '', 'fence_name': name},
    );
  }

  final String id;
  final String name;

  /// The type of its events: `watcher` or `geofence`.
  final String kind;
  final bool isFile;
  final bool isOn;

  /// The same for a copy of it.
  String get key => '$kind:$id';

  /// Null when version 2 cannot wait for it. That of a place is for both ways.
  final CronTrigger? trigger;

  /// What its events said, without what was different each time.
  final Map<String, String> payload;

  /// The place of an absolute path in the new workspace. The directory of the
  /// app has another name after each installation on iOS, so only the end counts.
  static String? _inWorkspace(String target, String workspace) {
    if (target.isEmpty) return null;
    final marker = '$workspace/';
    final at = target.lastIndexOf(marker);
    final path = at >= 0 ? target.substring(at + marker.length) : target;
    final isOutside =
        path.isEmpty || path.startsWith('/') || path.split('/').contains('..');
    return isOutside ? null : path;
  }
}

/// A rule of version 1: a condition on events, and a task.
final class LegacyRule {
  LegacyRule(JsonMap json)
    : id = json.text('id') ?? 'rule',
      name = json.text('name') ?? json.text('task') ?? 'Rule',
      task = json.str('task')?.trim() ?? '',
      isOn = json.boolean('enabled') ?? true,
      _next = json.text('chain_rule_id'),
      _isRoute = (json.str('description') ?? '').startsWith(
        'Cross-channel route',
      ),
      _condition = json.object('condition') ?? const {};

  static const int _maxChain = 5;

  /// The messengers version 1 had. A rule could name one of them.
  static const Set<String> _channels = {
    'telegram', 'discord', 'slack', 'signal', 'whatsapp', //
  };

  final String id;
  final String name;
  final String task;
  final bool isOn;
  final String? _next;

  /// Made by the tool that passed messages on from one messenger to another.
  final bool _isRoute;
  final JsonMap _condition;

  String get _type => _condition.text('event_type') ?? '*';
  String get _source => _condition.str('source_pattern') ?? '';
  String get _field => _condition.str('payload_field') ?? '';
  String get _operator => _condition.str('operator') ?? 'contains';
  String get _value => _condition.str('value') ?? '';

  /// The same for a copy of it.
  String get key => 'rule:$id';

  bool get _isForMessages => _isRoute || _type == 'channelMessage';

  /// Whether [other] ran after this one.
  bool leadsTo(LegacyRule other) => _next == other.id;

  /// The task, followed by those of the rules that ran after this one.
  String taskWithChain(List<LegacyRule> rules) {
    final chain = [this];
    while (chain.length <= _maxChain) {
      final next = rules.where((rule) => rule.id == chain.last._next);
      if (next.isEmpty || !next.first.isOn || next.first.task.isEmpty) break;
      chain.add(next.first);
    }
    if (chain.length == 1 || task.isEmpty) return task;
    return [
      for (final (index, rule) in chain.indexed)
        index == 0 ? rule.task : 'After that: ${rule.task}',
    ].join('\n\n');
  }

  /// What of [source] set this rule off.
  List<CronTrigger> triggersFrom(LegacySourceOfEvents source) {
    final trigger = source.trigger;
    if (trigger == null ||
        _isForMessages ||
        _type != '*' && _type != source.kind ||
        !_isFrom(source.key)) {
      return const [];
    }
    if (trigger is! PlaceCrossed) {
      return [if (_isTrueFor(source.payload)) trigger];
    }
    final arrives = _isTrueFor({...source.payload, 'transition': 'enter'});
    final leaves = _isTrueFor({...source.payload, 'transition': 'exit'});
    if (!arrives && !leaves) return const [];
    return [
      PlaceCrossed(
        name: trigger.name,
        latitude: trigger.latitude,
        longitude: trigger.longitude,
        radius: trigger.radius,
        move: arrives && leaves
            ? PlaceMove.both
            : arrives
            ? PlaceMove.arrive
            : PlaceMove.leave,
      ),
    ];
  }

  /// Whether [job] set this rule off, which version 1 did when it began. One that
  /// waited for just anything does not count: it was not about scheduled tasks.
  bool isSetOffBy(LegacyJob job) =>
      !_isRoute &&
      (_type == 'cron' || _type == '*' && '$_source$_field'.isNotEmpty) &&
      _isFrom('cron:${job.id}') &&
      _isTrueFor({'job_id': job.id, 'task': job.task});

  bool _isFrom(String source) =>
      source.toLowerCase().contains(_source.toLowerCase());

  /// A field nobody can know beforehand, such as the distance, is never true.
  bool _isTrueFor(Map<String, String> payload) {
    if (_field.isEmpty) return true;
    final value = payload[_field];
    if (value == null) return false;
    switch (_operator) {
      case 'exists':
        return true;
      case 'equals':
        return value == _value;
      case 'regex':
        try {
          return RegExp(_value, caseSensitive: false).hasMatch(value);
        } on FormatException {
          return false;
        }
      default:
        return value.toLowerCase().contains(_value.toLowerCase());
    }
  }

  /// For a rule that waited for a message or a webhook. Version 1 offered both
  /// and never told rules about them.
  CronTrigger? get neverToldTrigger {
    if (_type == 'webhook' && _field.isEmpty) return const WebhookCame();
    if (!_isForMessages) return null;
    final hasText = _field == 'text' && _operator == 'contains';
    if (_field.isNotEmpty && !hasText) return null;
    final [channel, ...rest] = _source.toLowerCase().split(':');
    if (channel.isNotEmpty && !_channels.contains(channel)) return null;
    return _checkedTrigger(
      MessageCame(
        channel: channel.isEmpty ? null : channel,
        chat: rest.isEmpty || rest.last.isEmpty ? null : rest.join(':'),
        text: hasText && _value.trim().isNotEmpty ? _value.trim() : null,
      ),
    );
  }
}

/// [trigger] if version 2 can run it.
CronTrigger? _checkedTrigger(CronTrigger trigger) {
  try {
    checkTrigger(trigger);
    return trigger;
  } on RuntimeRefusal {
    return null;
  }
}
