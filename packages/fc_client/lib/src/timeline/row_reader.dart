import 'package:collection/collection.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../api/timeline.dart';
import 'failure_facts.dart';
import 'key_book.dart';
import 'message_texts.dart';
import 'row_facts.dart';
import 'step_names.dart';
import 'step_writer.dart';
import 'stretch.dart';
import 'tool_facts.dart';

/// Rows that make one stretch, from old to new.
typedef RowGroup = ({
  List<HermesMessage> rows,

  /// Something can be missing before them.
  bool isCutOff,
});

/// Turns rows of a transcript into stretches.
final class RowReader {
  const RowReader({required this._keys, required this._file});

  final KeyBook _keys;
  final FileMaker _file;

  /// Reads [rows], from old to new. [isStart] says that nothing is before them.
  /// The stretches [before] and [behind] them are not made of them.
  List<Stretch> read(
    List<HermesMessage> rows, {
    bool isStart = true,
    List<Stretch> before = const [],
    List<Stretch> behind = const [],
  }) {
    final groups = groupsOf(rows, isStart: isStart);
    final names = _namesOf(groups, {
      for (final other in before.followedBy(behind)) other.key,
    });
    final turns = _turnsOf(groups, names, before, behind);
    final result = <Stretch>[];
    var last = before.lastOrNull;
    for (final (index, group) in groups.indexed) {
      final isNote = _isNote(group);
      final stretch = _stretch(
        group,
        names[index],
        turn: turns[index],
        after: isNote ? last : null,
      );
      if (isNote && index > 0) last!.goesOn = last.goesOnIn(stretch);
      last = stretch;
      if (!stretch.isEmpty) result.add(stretch);
    }
    return result;
  }

  /// A name for each of [groups]. What was shown as one turn can turn out to be
  /// two, and then the one that begins like that keeps the name.
  List<String> _namesOf(List<RowGroup> groups, Set<String> taken) {
    final owners = <String, int>{for (final name in taken) name: -1};
    final known = [
      for (final (:rows, isCutOff: _) in groups)
        rows.map((row) => _keys.stretchOf(row.rowId)).nonNulls.firstOrNull,
    ];
    bool beginsLikeThat(int index) =>
        _keys.stretchOf(groups[index].rows.first.rowId) == known[index];
    for (final (index, name) in known.indexed) {
      if (name == null) continue;
      final owner = owners[name];
      if (owner == null || owner >= 0 && !beginsLikeThat(owner)) {
        owners[name] = index;
      }
    }
    String unused(int index) {
      final first = groups[index].rows.first;
      final own = _headOf(first)?.id ?? idOf(first);
      var name = own;
      for (var part = 2; owners.containsKey(name); part++) {
        name = '$own.$part';
      }
      owners[name] = index;
      if (name != own) _keys.setStretch(first.rowId!, name);
      return name;
    }

    return [
      for (final (index, name) in known.indexed)
        name != null && owners[name] == index ? name : unused(index),
    ];
  }

  static bool _isNote(RowGroup group) =>
      group.rows.first.part == RowRole.steering;

  /// The name of the turn that each of [groups] is a part of. The reply is named
  /// after it, and keeps that name when what is before it turns out to be
  /// another turn.
  List<String> _turnsOf(
    List<RowGroup> groups,
    List<String> keys,
    List<Stretch> before,
    List<Stretch> behind,
  ) {
    if (groups.isEmpty) return const [];
    final starts = <int>[];
    for (final (index, group) in groups.indexed) {
      starts.add(_isNote(group) && index > 0 ? starts.last : index);
    }
    final names = <int, String>{};
    void claim(int start, String name) {
      if (!names.containsValue(name)) names.putIfAbsent(start, () => name);
    }

    if (behind.isNotEmpty && behind.first.isNote) {
      claim(starts.last, behind.first.turn);
    }
    // More than one row was the reply of a turn while that went on. When they
    // turn out to be of two turns, the last one was that for longer.
    for (final (index, group) in groups.indexed.toList().reversed) {
      for (final row in group.rows.reversed) {
        final known = _keys.replyOf(row.rowId);
        if (known != null) claim(starts[index], known);
      }
    }
    if (_isNote(groups.first) && before.isNotEmpty) claim(0, before.last.turn);
    final taken = {
      for (final other in before.followedBy(behind)) other.turn,
      ...names.values,
    };
    for (final start in {...starts}) {
      if (names.containsKey(start)) continue;
      final own = _keys.turnOf(keys[start]) ?? keys[start];
      var name = own;
      for (var part = 2; !taken.add(name); part++) {
        name = '$own.$part';
      }
      if (name != own) _keys.setTurn(keys[start], name);
      names[start] = name;
    }
    return [for (final start in starts) names[start]!];
  }

  /// Parts [rows] where something begins.
  List<RowGroup> groupsOf(List<HermesMessage> rows, {bool isStart = true}) {
    final result = <RowGroup>[];
    var group = <HermesMessage>[];
    var isCutOff = !isStart;
    var hasEnding = false;
    var hasFailed = false;
    // Said before tools that only tidy up, which makes it the answer when
    // nothing follows.
    var hasAnswer = false;
    final calls = <String>{};
    final open = <String>{};
    // The turn that the group is of, if the machine says that.
    String? turn;

    void close({bool isInside = false}) {
      if (group.isEmpty) return;
      result.add((rows: group, isCutOff: isCutOff));
      // A summary does not tell what the turn behind it began with.
      isCutOff = isCutOff && group.last.part == RowRole.summary;
      group = [];
      hasEnding = false;
      hasFailed = false;
      hasAnswer = false;
      if (isInside) return;
      turn = null;
      calls.clear();
      open.clear();
    }

    for (final (index, row) in rows.indexed) {
      final part = row.part;
      if (part == RowRole.nothing) continue;
      if (part == RowRole.summary && _isInside(rows, index, isStart: isStart)) {
        continue;
      }
      final own = row.turnId;
      final isBehindSummary = group.lastOrNull?.part == RowRole.summary;
      final isOther = turn == null ? isBehindSummary : own != turn;
      if (own != null && isOther) close();
      final isToldApart = own != null && own == turn;
      turn = own ?? turn;
      switch (part) {
        case RowRole.nothing:
        case RowRole.steering:
          close(isInside: true);
          // Only what the agent does now can still be of this turn.
          hasEnding = true;
        case RowRole.user ||
            RowRole.wakeUp ||
            RowRole.notice ||
            RowRole.summary:
          close();
        case RowRole.hiddenPrompt:
          // In the middle of a turn it is a nudge that belongs to the turn.
          // After an answer it starts something new.
          if (hasEnding && !isToldApart) close();
        case RowRole.failure:
          hasEnding = true;
          hasFailed = true;
        case RowRole.agent:
          if (hasFailed && !isToldApart) close();
          final hasText = row.storedText.trim().isNotEmpty;
          hasEnding =
              row.toolCalls.isEmpty &&
              (row.wasInterrupted || hasText && row.finishReason != 'length');
          hasAnswer = _hasOnlyChores(row) && (hasText || hasAnswer);
          for (final known in [calls, open]) {
            known
              ..clear()
              ..addAll(row.toolCalls.map((call) => call.id));
          }
        case RowRole.toolResult:
          // The machine was started again and reports what became of a call in
          // an older turn, before it goes on with that.
          if (hasEnding && !isToldApart && !calls.contains(row.toolCallId)) {
            close();
          }
          open.remove(row.toolCallId);
          hasEnding = hasAnswer && open.isEmpty;
      }
      group.add(row);
    }
    close();
    return result;
  }

  /// Whether the summary at [index] stands in the middle of a turn, where its
  /// pause was told while it was made. A hidden prompt can begin a turn or be a
  /// nudge in it: that is known when the row before it is.
  static bool _isInside(
    List<HermesMessage> rows,
    int index, {
    required bool isStart,
  }) {
    final after = rows.skip(index + 1).firstWhereOrNull(_isOfTurn);
    if (after?.turnId == null) return false;
    final before = rows.take(index).lastWhereOrNull(_isOfTurn);
    if (before != null) return before.turnId == after!.turnId;
    return switch (after!.part) {
      RowRole.steering => true,
      RowRole.hiddenPrompt => !isStart,
      final part => part.isWork,
    };
  }

  static bool _isOfTurn(HermesMessage row) =>
      row.part != RowRole.summary && row.part != RowRole.nothing;

  static bool _hasOnlyChores(HermesMessage row) =>
      row.toolCalls.isNotEmpty &&
      row.toolCalls.every(
        (call) => isChore(unwrapCall(call.name, call.arguments).name),
      );

  /// [group] is a part of [turn], and goes on with it where [after] ends.
  Stretch _stretch(
    RowGroup group,
    String key, {
    required String turn,
    Stretch? after,
  }) {
    final (:rows, :isCutOff) = group;
    final first = rows.first;
    final head = _headOf(first);
    final isIncomplete = isCutOff && head == null;
    final stretch =
        Stretch(
            key,
            head: head,
            at: first.timestamp,
            turn: turn,
            names: isIncomplete || _isStartTaken(rows, key)
                ? StepNames.cutOff(key, row: first.rowId)
                : after == null
                ? null
                : StepNames.after(after.names),
          )
          ..rows.addAll(rows)
          ..turnId = rows.last.turnId
          ..isCutOff = isIncomplete;
    final writer = StepWriter(stretch, _file);

    for (final (index, row) in rows.indexed) {
      // It was named before the rows in front of it were known.
      final id = _keys.stepOf(row.rowId);
      switch (row.part) {
        case RowRole.agent when row.isEmptyAnswer:
          stretch.failure = failureOf(
            id: stretch.failureId,
            at: row.timestamp,
            reason: 'empty_response',
            hadEffects: stretch.steps.any((step) => step.uses.isNotEmpty),
          );
        case RowRole.agent:
          if (id != null) stretch.resume(id);
          final results = rows
              .skip(index + 1)
              .takeWhile((row) => row.part == RowRole.toolResult);
          writer.agentRow(
            row,
            useIds: {
              for (final row in results)
                ?row.toolCallId: ?_keys.stepOf(row.rowId),
            },
          );
        case RowRole.toolResult:
          writer.toolRow(row, knownId: id);
        case RowRole.failure:
          stretch.failure = _failureOf(row, stretch);
        default:
      }
    }
    writer.end();
    if (stretch.failure != null) {
      final reply = stretch.replyStep;
      reply?.text = reply.text?.copyWith(end: ReplyEnd.failed);
    }
    final began = first.timestamp;
    final ended = rows.last.timestamp;
    if (began != null && ended != null && rows.length > 1) {
      final took = ended.difference(began);
      if (!took.isNegative) stretch.duration = took;
    }
    return stretch;
  }

  /// Whether a later one of [rows] has the name of the first step of [key]. That
  /// was seen first when the machine went on with a turn, and nobody knew that
  /// there was something before it.
  bool _isStartTaken(List<HermesMessage> rows, String key) {
    final start = StepNames(key).place;
    final steps = rows.skipWhile((row) => row.part != RowRole.agent);
    if (steps.skip(1).any((row) => _keys.stepOf(row.rowId) == start)) {
      return true;
    }
    return steps
        .skipWhile((row) => row.toolCalls.isEmpty)
        .skip(1)
        .skipWhile((row) => row.part == RowRole.toolResult)
        .any((row) => _keys.stepOf(row.rowId) == StepNames(key).nextUse);
  }

  /// The id of the message in [row]: the one it had here, the one it was sent
  /// with, or one that follows from the row.
  String idOf(HermesMessage row) {
    final known = _keys.messageOf(row.rowId);
    if (known != null) return known;
    final sent = row.submissionIds.firstOrNull;
    if (sent != null) return _keys.nameOf(sent);
    if (row.turnId case final turn? when row.part.isOfNobody) {
      return 'turn:$turn';
    }
    return row.messageUid ?? 'row:${row.rowId ?? row.timestamp}';
  }

  TimelineItem? _headOf(HermesMessage row) {
    final id = idOf(row);
    switch (row.part) {
      case RowRole.user || RowRole.steering:
        final content = userText(row.storedText, anchor: id, file: _file);
        final isSteering = row.part == RowRole.steering;
        return UserMessage(
          id: id,
          at: row.timestamp,
          text: content.text,
          files: content.files,
          author: row.metadata.text('author') ?? row.raw.text('sender_name'),
          origin: row.metadata.text('origin') ?? row.raw.text('platform'),
          wasSteering: isSteering,
          canEdit: !isSteering && row.rowId != null && row.isActive,
          rowId: row.rowId,
        );
      case RowRole.summary:
        return ChatNotice(
          id: id,
          at: row.timestamp,
          kind: NoticeKind.compacted,
        );
      case RowRole.wakeUp || RowRole.notice:
        final isModel = row.displayKind == 'model_switch';
        return ChatNotice(
          id: id,
          at: row.timestamp,
          kind: isModel ? NoticeKind.modelChanged : NoticeKind.message,
          text: isModel
              ? modelNameIn(row.storedText, row.metadata)
              : _remarkIn(row),
        );
      default:
        return null;
    }
  }

  String _remarkIn(HermesMessage row) {
    final shown = row.metadata.text('display_text');
    if (shown != null) return shown;
    if (row.displayKind == 'auto_continue') return '';
    final line = row.storedText
        .replaceFirst(RegExp(r'^\s*\[(?:IMPORTANT:\s*)?'), '')
        .trimLeft()
        .split('\n')
        .first;
    return line.length <= 300 ? line : '${line.substring(0, 300)}…';
  }

  ChatFailure? _failureOf(HermesMessage row, Stretch stretch) {
    final surface = row.metadata.object('error_surface');
    return failureOf(
      id: stretch.failureId,
      at: row.timestamp,
      surface: surface == null ? null : HermesErrorSurface.fromJson(surface),
      reason: row.metadata.text('failure') ?? row.metadata.text('code'),
      message: row.metadata.text('error') ?? row.storedText,
      hadEffects: stretch.steps.any((step) => step.uses.isNotEmpty),
    );
  }
}

/// The model a notice about a change is about.
String modelNameIn(String text, JsonMap metadata) =>
    metadata.text('model') ??
    metadata.text('model_name') ??
    RegExp(r'\b(?:to|now)\s+`?([\w./:@-]+?)`?(?=\s|\.\s|\.?\]|\.?$)')
        .firstMatch(text)?[1] ??
    '';
