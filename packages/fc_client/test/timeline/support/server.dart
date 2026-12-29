import 'package:fc_client/src/timeline/catch_up.dart';
import 'package:fc_client/src/timeline/key_book.dart';
import 'package:fc_client/src/timeline/timeline_book.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import 'described.dart';
import 'outgoing.dart';

/// A server whose events and rows a test writes by hand. The [book] shows the
/// events at once while it [isConnected].
final class Server {
  Server({this.isPhone = false});

  /// Whether it is the gateway of this app.
  final bool isPhone;
  late TimelineBook book = _bookWith();

  TimelineBook _bookWith({KeyBook? keys}) =>
      TimelineBook(file: namedFile, keys: keys)..isOwnGateway = isPhone;

  /// The number of the turn that runs.
  int generation = 1;

  /// The turn whose rows are stored, as our gateway says it in each of them.
  String? turnId;

  /// The place in the line that the turn had, if it has one of its own.
  String? admissionId;
  final List<HermesMessage> rows = [];
  DateTime now = DateTime.utc(2026, 12, 27, 12);

  /// Everything it said, for those who ask again.
  final List<HermesFrame> events = [];
  bool isConnected = true;

  bool event(String type, [JsonMap payload = const {}]) {
    final frame = HermesFrame.decode({
      'type': type,
      'session_id': 's',
      'seq': events.length + 1,
      'execution_generation': generation,
      'admission_id': admissionId ?? 'admission-$generation',
      'payload': payload,
    })!;
    events.add(frame);
    return isConnected && apply(frame);
  }

  bool apply(HermesFrame frame) => book.apply(
    frame.event,
    generation: frame.executionGeneration,
    admissionId: frame.admissionId,
  );

  // What a turn says.

  /// The message [id] starts a turn, or one goes on that nobody typed.
  void start({String? id, String? text, int? userRow}) =>
      event('message.start', {
        'turn_id': turnId ?? 'turn-${id ?? generation}',
        'user_text': ?text,
        'user_submission_id': ?id,
        'user_row_id': ?userRow,
      });

  void step(int number) => event('agent.step', {'iteration': number});

  void say(String text, {int? segment, int? offset}) => event('message.delta', {
    'text': text,
    'segment': ?segment,
    'offset': ?offset,
  });

  void interim(String text, {int? segment}) => event('message.interim', {
    'text': text,
    'already_streamed': true,
    'segment': ?segment,
  });

  /// Ids that are long enough to be the only ones of their kind.
  static String idOf(String command) => 'call_7f3a91c2$command';

  /// A tool from its start to its end.
  void tool(String command, {String name = 'terminal', String result = 'ok'}) {
    call(command, name: name);
    done(command, name: name, result: result);
  }

  void call(String command, {String name = 'terminal'}) => event('tool.start', {
    'tool_id': idOf(command),
    'name': name,
    'args': {'command': command},
  });

  void done(
    String command, {
    String name = 'terminal',
    String result = 'ok',
    bool isError = false,
  }) => event('tool.complete', {
    'tool_id': idOf(command),
    'name': name,
    'args': {'command': command},
    'result': result,
    'is_error': isError,
    'duration_s': 0.1,
  });

  /// The tool that a model called with the number [id] runs [command]. Without
  /// that nobody knows any more what became of it.
  void numberedTool(String id, [String? command]) {
    final args = {'command': ?command};
    event('tool.start', {'tool_id': id, 'name': 'terminal', 'args': args});
    event('tool.complete', {
      'tool_id': id,
      'name': 'terminal',
      'args': args,
      'result': command == null ? 'Error: lost' : 'ok',
      'is_error': command == null,
    });
  }

  void end(
    String text, {
    String status = 'complete',
    bool? wasPreviewed,
    bool? wasReused,
    int? userRow,
    int? row,
    String? footer,
    JsonMap? answered,
  }) => event('message.complete', {
    'answered': ?answered,
    'text': footer == null ? text : '$text\n\n$footer',
    'runtime_footer': ?footer,
    'status': status,
    'outcome': status == 'complete' ? 'completed' : 'cancelled',
    'response_previewed': ?wasPreviewed,
    'response_reused': ?wasReused,
    'persisted_turn': {'user_row_id': ?userRow, 'final_assistant_row_id': ?row},
  });

  /// The user sends a note from here, which the turn that runs gets.
  void note(String id, String text) => book
    ..setOutgoing([outgoing(id, text)])
    ..setOutgoing(const [])
    ..markSteering(id);

  // What it stores.

  int _store(JsonMap row) {
    now = now.add(const Duration(seconds: 1));
    final id = 101 + rows.length;
    rows.add(
      HermesMessage.fromJson({
        'id': id,
        'timestamp': now.millisecondsSinceEpoch / 1000,
        'turn_id': ?turnId,
        ...row,
      }),
    );
    return id;
  }

  int userRow(String text, {String? id}) => _store({
    'role': 'user',
    'content': text,
    if (id != null) 'display_metadata': {'submission_id': id},
  });

  int failedRow(JsonMap surface) => _store({
    'role': 'assistant',
    'content': 'Your request was not processed.',
    'display_kind': 'failed_turn',
    'display_metadata': {'error': 'No provider', 'error_surface': surface},
  });

  /// A message that was taken out of what the model reads, and [notice] why.
  int refusedRow(String text, {required String notice, String? id}) => _store({
    'role': 'user',
    'content': text,
    'active': 0,
    'compacted': 1,
    'display_kind': 'content_refused',
    'display_metadata': {
      'submission_id': ?id,
      'content_refused': {'notice': notice},
    },
  });

  int hiddenRow(String text) =>
      _store({'role': 'user', 'content': text, 'display_kind': 'hidden'});

  int noteRow(String text) =>
      _store({'role': 'user', 'content': text, 'display_kind': 'steer'});

  /// A summary, which stands before the last row, or before the row [before],
  /// although it is newer. Our gateway marks it in another way than Hermes does.
  void summaryRow({int? before, String text = 'What was said'}) {
    _store({
      'role': 'user',
      'content': text,
      if (isPhone) ...{
        'display_kind': 'hidden',
        'row_kind': 'compaction',
      } else
        '_compressed_summary': 1,
    });
    final summary = rows.removeLast();
    final place = rows.indexWhere((row) => row.rowId == before);
    rows.insert(place < 0 ? rows.length - 1 : place, summary);
  }

  int failureRow() => _store({
    'role': 'assistant',
    'display_kind': 'failed_turn',
    'content': 'It did not work.',
  });

  int agentRow(
    String text, {
    List<String> calls = const [],
    String name = 'terminal',
    bool isInterrupted = false,
    String? thought,
    String? footer,
    JsonMap? metadata,
  }) => _store({
    'display_metadata': ?metadata,
    'role': 'assistant',
    'content': text,
    'reasoning': ?thought,
    'finish_reason': calls.isEmpty ? 'stop' : 'tool_calls',
    if (footer != null) 'display_metadata': {'runtime_footer': footer},
    if (isInterrupted) 'display_metadata': {'interrupted': true},
    'tool_calls': [
      for (final call in calls)
        {
          'id': idOf(call),
          'type': 'function',
          'function': {'name': name, 'arguments': '{"command":"$call"}'},
        },
    ],
  });

  int resultRow(
    String command, {
    String text = 'ok',
    String name = 'terminal',
    bool isCut = false,
  }) => _store({
    'role': 'tool',
    'tool_call_id': idOf(command),
    'tool_name': name,
    'content': text,
    if (isCut) 'content_truncated': true,
  });

  /// The step of a model that only numbers its [calls], and what they run.
  int numberedRow(Map<String, String> calls, {String text = ''}) => _store({
    'role': 'assistant',
    'content': text,
    'finish_reason': 'tool_calls',
    'tool_calls': [
      for (final MapEntry(key: id, value: command) in calls.entries)
        {
          'id': id,
          'type': 'function',
          'function': {
            'name': 'terminal',
            'arguments': '{"command":"$command"}',
          },
        },
    ],
  });

  int numberedResult(String id) => _store({
    'role': 'tool',
    'tool_call_id': id,
    'tool_name': 'terminal',
    'content': 'ok',
  });

  // What the chat does.

  /// Reads the last rows, all of them or those from [from] on.
  void load({int from = 101}) {
    final page = rows.where((row) => row.rowId! >= from).toList();
    book.showEnd(page, isStart: from == 101, asOf: book.mark);
  }

  /// Reads those from [from] on that come before what is here.
  void loadOlder({int from = 101}) => book.showOlder(
    book.unseenBefore([
      for (final row in rows)
        if (row.rowId! >= from && row.rowId! <= book.stretches.firstRow!) row,
    ]),
    isStart: from == 101,
  );

  /// The connection is back. The rows from [from] on are read, and the events
  /// behind the first [seen] ones are told again. Null stands for a server that
  /// does not know them any more. When it [wasIdle], the turn that they tell of
  /// began only afterwards. The last [news] of the events came after the machine
  /// had said what runs. The rows are as they were at [asOf].
  void reconnect({
    int from = 101,
    int? seen,
    int news = 0,
    DateTime? startedAt,
    bool wasIdle = false,
    int? asOf,
  }) {
    isConnected = true;
    book.loseTrack(again: seen != null);
    CatchUp(
      rows: rows.where((row) => row.rowId! >= from).toList(),
      frames: seen == null ? const [] : events.sublist(seen),
      running: wasIdle
          ? null
          : (generation: generation, turnId: turnId, startedAt: startedAt),
      position: wasIdle ? seen : events.length - news,
    ).run(book, isStart: from == 101, asOf: asOf ?? book.mark, apply: apply);
  }

  /// The machine was started again and does not know what became of [id].
  void cutOff(String id) => book.setPending([
    HermesAdmission.fromJson({
      'admission_id': 'admission-of-$id',
      'status': 'unknown',
      'input_id': id,
    }),
  ], isHeld: false);

  /// The app is ended, and starts again with the last [count] rows and the names
  /// that it remembers.
  void restartApp({int count = 50}) {
    isConnected = false;
    final known = book.lastRows(count);
    final keys = book.keys.toJson(known);
    final notes = book.waiting.unreadNotes;
    book = _bookWith(keys: KeyBook.fromJson(keys))
      ..showEnd(known, isStart: known.first.rowId == 101, asOf: 0)
      ..waiting.addNotes(notes);
  }

  /// The same chat on a phone that has nothing but the rows.
  TimelineBook get loaded => _bookWith()..showEnd(rows, isStart: true, asOf: 0);
}
