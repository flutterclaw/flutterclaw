import 'dart:convert';

import 'package:fc_client/fc_client.dart';

import '../../app/state/preferences.dart';
import '../../local/this_phone.dart';
import '../accounts/account_facts.dart';

/// Something worth knowing that asks for no answer.
sealed class Update {
  const Update(this.id, {this.at});

  /// The same news keeps its id, the next news of the same thing has another one.
  final String id;

  /// Null for something that is so at the moment, and ends by itself when it is
  /// repaired. Such things come first.
  final DateTime? at;
}

/// A routine ran.
final class RoutineUpdate extends Update {
  RoutineUpdate(this.routine)
    : super(
        'routine ${routine.machineId}/${routine.id} '
        '${routine.lastRunAt?.millisecondsSinceEpoch}'
        // It can turn out after the user has seen the run.
        '${routine.lastResult == RoutineResult.notSent ? ' not sent' : ''}',
        at: routine.lastRunAt,
      );

  final Routine routine;

  bool get hasFailed => routine.lastResult == RoutineResult.failed;

  /// It worked, and its result did not reach its chat.
  bool get isNotSent => routine.lastResult == RoutineResult.notSent;

  /// Its machine says that nobody has read it, wherever that may have been.
  bool get isUnread => routine.unreadCount > 0;
}

/// A machine cannot be used until the user does something.
final class MachineUpdate extends Update {
  MachineUpdate(this.machine, this.trouble)
    : super('${_now}machine ${machine.id} ${trouble.kind.name}');

  final Machine machine;
  final Trouble trouble;

  bool get isSignedOut => switch (trouble.kind) {
    TroubleKind.signInNeeded ||
    TroubleKind.signedOut ||
    TroubleKind.rejected => true,
    _ => false,
  };
}

/// The last turn of a chat broke off, and nobody has written there since.
final class ChatUpdate extends Update {
  ChatUpdate(this.chat, {required DateTime failedAt})
    : super(
        'chat ${chat.ref.machineId}/${chat.ref.chatId} '
        '${failedAt.millisecondsSinceEpoch}',
        at: failedAt,
      );

  final ChatSummary chat;
}

/// Agents of this phone cannot answer until the user does something about an
/// account.
final class AccountUpdate extends Update {
  AccountUpdate(this.account, this.health)
    : super('${_now}account ${account.id} ${health.name}');

  final ProviderView account;
  final AccountHealth health;
}

/// A machine can be used, but not what this phone lends to it.
final class LendingUpdate extends Update {
  LendingUpdate(this.machine, this.trouble)
    : super('${_now}lending ${machine.id} ${trouble.kind.name}');

  final Machine machine;
  final Trouble trouble;
}

/// People cannot reach the agents of this phone through a messenger.
final class ChannelUpdate extends Update {
  ChannelUpdate(this.channel) : super('${_now}channel ${channel.id}');

  final ChannelView channel;
}

/// A device offers its abilities to the agents since a short while.
final class HelperUpdate extends Update {
  HelperUpdate(this.helper)
    : super(
        'helper ${helper.nodeId} ${helper.approvedAt?.millisecondsSinceEpoch}',
        at: helper.approvedAt,
      );

  final NodeSummary helper;
}

/// Voice notes come in, and the phone cannot turn them into text.
final class VoiceNoteUpdate extends Update {
  const VoiceNoteUpdate() : super('${_now}voice note');
}

/// What version 1 left on this phone is not needed any more. Said once: it keeps
/// its id.
final class OldVersionUpdate extends Update {
  const OldVersionUpdate({required DateTime since})
    : super('old version', at: since);
}

/// What 2.0.0 had left behind of version 1 has arrived. Said once, like
/// [OldVersionUpdate].
final class MoreMovedUpdate extends Update {
  MoreMovedUpdate(this.report)
    : super('more from version 1', at: report.finishedAt);

  /// Only of these things.
  final MigrationReport report;
}

/// The link to WhatsApp of version 1 waits for the owner to go on with it.
final class OldWhatsAppUpdate extends Update {
  const OldWhatsAppUpdate(this.number) : super('${_now}old whatsapp');

  /// In digits.
  final String number;
}

/// The ids of what holds at the moment begin with it.
const _now = '! ';

/// A machine with what there is to know about it.
typedef MachineNews = ({Machine machine, MachineLink link, Trouble? warning});

/// Everything that is news at [now]: what holds at the moment first, then what
/// happened in the last days, newest first. Only the last run of a routine
/// counts, the others are on its own page.
List<Update> collectUpdates({
  required DateTime now,
  required List<MachineNews> machines,
  required List<Routine> routines,
  required List<ChannelView> channels,
  required List<NodeSummary> helpers,
  required List<ProviderView> accounts,
  List<ChatUpdate> chats = const [],
  DateTime? oldVersionKeptUntil,
  MigrationReport? moreMoved,
  String? oldWhatsApp,
  bool hasMissedVoice = false,
}) {
  final since = now.subtract(const Duration(days: 7));
  bool isRecent(DateTime? at) => at != null && at.isAfter(since);
  return [
    for (final account in accounts)
      if (healthOf(account) case final health when health.needsUser)
        AccountUpdate(account, health),
    for (final (:machine, :link, :warning) in machines)
      if (link case LinkBlocked(:final trouble))
        MachineUpdate(machine, trouble)
      else if (warning != null)
        LendingUpdate(machine, warning),
    for (final channel in channels)
      if (channel.needsOwner) ChannelUpdate(channel),
    if (oldWhatsApp != null) OldWhatsAppUpdate(oldWhatsApp),
    if (hasMissedVoice) const VoiceNoteUpdate(),
    ...[
      for (final routine in routines)
        if (isRecent(routine.lastRunAt) &&
            (routine.lastResult == RoutineResult.ok ||
                routine.lastResult == RoutineResult.notSent ||
                routine.lastResult == RoutineResult.failed))
          RoutineUpdate(routine),
      for (final helper in helpers)
        if (!helper.isWaiting && isRecent(helper.approvedAt))
          HelperUpdate(helper),
      for (final chat in chats)
        if (isRecent(chat.at)) chat,
      // These also when nobody looked for weeks after that day.
      if (moreMoved != null) MoreMovedUpdate(moreMoved),
      if (oldVersionKeptUntil != null && !oldVersionKeptUntil.isAfter(now))
        OldVersionUpdate(since: oldVersionKeptUntil),
    ]..sort((a, b) => b.at!.compareTo(a.at!)),
  ];
}

/// What the user has seen of the updates, and what they have cleared away. Kept
/// on the phone.
final class UpdateMemory {
  UpdateMemory(Preferences preferences)
    : _seen = preferences.text('inbox_seen'),
      _cleared = preferences.text('inbox_cleared');

  final Preference<String?> _seen;
  final Preference<String?> _cleared;

  /// More are not kept. Far more than a week brings.
  static const int _most = 400;

  /// When this changes, [shown] gives something else.
  Live<String?> get changes => _cleared;

  List<Update> shown(List<Update> all) {
    final cleared = _read(_cleared).toSet();
    return [
      for (final update in all)
        if (!cleared.contains(update.id)) update,
    ];
  }

  /// The ids of those among [all] the user has never seen. None at the very first
  /// time: then everything would be marked.
  Set<String> unseen(List<Update> all) {
    if (_seen.value == null) return const {};
    final seen = _read(_seen).toSet();
    return {
      for (final update in all)
        if (!seen.contains(update.id)) update.id,
    };
  }

  /// The user has [all] of them on the screen.
  void see(List<Update> all) => _add(_seen, [for (final u in all) u.id], all);

  /// [all] are those that hold now, cleared or not.
  void clear(Iterable<String> ids, {required List<Update> all}) =>
      _add(_cleared, ids, all);

  void restore(Iterable<String> ids) {
    final gone = ids.toSet();
    _write(_cleared, [
      for (final id in _read(_cleared))
        if (!gone.contains(id)) id,
    ]);
  }

  /// Forgets what has been repaired, so that it is news when it comes back.
  void _add(Preference<String?> where, Iterable<String> ids, List<Update> all) {
    final holds = {for (final update in all) update.id};
    final before = _read(where);
    final next = {
      for (final id in before)
        if (!id.startsWith(_now) || holds.contains(id)) id,
      ...ids,
    }.toList();
    if (where.value != null &&
        next.length == before.length &&
        next.toSet().containsAll(before)) {
      return;
    }
    if (next.length > _most) {
      // What still holds is not forgotten, or it would be news once more.
      final kept = [
        ...next.where((id) => !holds.contains(id)),
        ...next.where(holds.contains),
      ];
      return _write(where, kept.sublist(kept.length - _most));
    }
    _write(where, next);
  }

  static List<String> _read(Preference<String?> from) {
    try {
      return switch (jsonDecode(from.value ?? '[]')) {
        final List<Object?> ids => ids.whereType<String>().toList(),
        _ => const [],
      };
    } on FormatException {
      return const [];
    }
  }

  static void _write(Preference<String?> to, List<String> ids) =>
      to.value = jsonEncode(ids);
}
