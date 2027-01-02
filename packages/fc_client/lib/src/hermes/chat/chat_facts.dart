import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../../api/chat_handle.dart';

/// What a machine lists as `pending`.
extension PendingPrompts on List<HermesAdmission> {
  /// What it works on, if that came from a message.
  HermesAdmission? get working => where(
    (admission) =>
        admission.status == AdmissionStatus.started && !admission.isSteering,
  ).firstOrNull;
}

/// What the machine says about a chat besides its messages.
final class ChatFacts {
  HermesSessionInfo _info = const HermesSessionInfo();
  HermesUsage? _usage;

  bool isRunning = false;
  DateTime? runningSince;

  /// The messages in the line of the machine, and the one it works on.
  List<HermesAdmission> pending = const [];

  /// The line waits for the user.
  bool isHeld = false;

  String? get title => _info.title;
  String? get model => _info.model;
  String? get provider => _info.provider;

  /// Null when nobody has chosen one.
  String? get effort => _info.reasoningEffort;

  /// What the machine asks of the model, also when nobody has chosen it.
  String? get effortInUse => _info.reasoningEffortWire;
  String? get source => _info.source;

  /// The chat somewhere else that this one is about.
  MessengerChat? get messenger => switch (_info.messenger) {
    {'channel': final String channel} && final chat => MessengerChat(
      channel: channel,
      name: chat.text('name'),
      isGroup: chat.str('chat_type') != 'direct',
    ),
    _ => null,
  };
  int? get contextUsed => _usage?.contextUsed;
  int? get contextLimit => _info.contextLength ?? _usage?.contextLength;

  int? get contextSummaryAt => _info.contextSummaryAt;

  static const Set<String> _remembered = {
    'title',
    'model',
    'provider',
    'reasoning_effort',
    'reasoning_effort_wire',
    'source',
    'deliver_to',
    'context_length',
    'context_summary_at',
  };

  /// Those facts that are still worth something when the machine cannot be
  /// asked. Give them back with [remember].
  JsonMap toJson() => {for (final key in _remembered) key: ?_info.raw[key]};

  void remember(JsonMap facts) => _merge(HermesSessionInfo.fromJson(facts));

  void takeSnapshot(HermesSnapshot snapshot) {
    _merge(snapshot.info);
    setRunning(snapshot.isRunning, since: snapshot.turnStartedAt);
    pending = snapshot.pending;
    isHeld = snapshot.queueHeld;
  }

  /// Takes what [event] says, except for the course of a turn. Returns whether
  /// it is about one of these facts.
  bool apply(HermesEvent event) {
    switch (event) {
      case SessionInfoEvent(:final info):
        _merge(info);
        setRunning(info.isRunning ?? isRunning, since: info.turnStartedAt);
        pending = info.pending ?? pending;
        isHeld = info.queueHeld ?? isHeld;
      case SessionUsageEvent(:final usage):
        _usage = usage;
      case SessionTitleEvent(:final title):
        _merge(HermesSessionInfo.fromJson({'title': title}));
      default:
        return false;
    }
    return true;
  }

  void setRunning(bool value, {DateTime? since}) {
    isRunning = value;
    runningSince = value ? since ?? runningSince : null;
  }

  void _merge(HermesSessionInfo update) {
    _info = _info.mergedWith(update);
    _usage = update.usage ?? _usage;
  }
}
