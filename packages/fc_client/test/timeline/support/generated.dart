import 'dart:convert';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

/// The user sends [text] to the turn that runs, which has the number
/// [generation].
final class Note {
  const Note(this.id, this.text, {required this.generation});

  final String id;
  final String text;
  final int generation;
}

/// The server ends and starts again: all connections are lost, and nobody can
/// ask for the events before it any more.
final class Restart {
  const Restart();
}

typedef _Call = ({
  String id,
  String name,
  String target,
  String arguments,
  String result,
});

final class _Turn {
  _Turn(this.number, {required this.submission, required this.userRow});

  final int number;

  /// Null when nobody typed what it does.
  final String? submission;
  final int userRow;

  String get id => 'turn-$number';
  String get admission => 'admission-$number';

  /// How often the model was asked, and how many texts it made.
  int steps = 0;
  int segment = 0;

  /// How much it told of the text with the number [segment].
  int offset = 0;

  /// Calls without a result.
  final List<_Call> open = [];
}

/// What a server does over time: each entry is an event that it sends or a row
/// that it stores.
///
/// Every text carries a word that no other one has, so that a test can follow
/// it through whatever happens.
final class Tape {
  Tape(
    this._random, {
    this.numbersCalls = false,
    this.isPhone = false,
    this.isQuiet = false,
  });

  final Random _random;

  /// Some models count their calls from zero in every answer.
  final bool numbersCalls;

  /// Whether the server is another phone. It ends more often and then goes on
  /// with its turns, it gives a number to thoughts without a text, it does not
  /// store a reply twice, and its rows say which turn they are of.
  final bool isPhone;

  /// Whether the server was told not to report what is said between tools. Then
  /// it does not count these texts either.
  final bool isQuiet;
  final List<Object> entries = [];
  int _turns = 0;
  int _generation = 0;
  int _row = 100;
  int _word = 0;
  int _seconds = 1798328508;

  /// When each turn began.
  final Map<int, DateTime> startedAt = {};

  /// Tools that ran when the server ended.
  final Set<String> cutOff = {};

  /// What a phone says of the turn that runs, as its rows do.
  final Map<int, String> turnIds = {};

  /// What each turn answers, unless nobody typed it.
  final Map<int, String> submissions = {};

  /// The turn whose rows are stored now.
  String? _turnId;

  /// The name of each turn, which it keeps when the server goes on with it.
  final Map<int, String> _admissions = {};

  /// From when to when the user had to say what becomes of a turn.
  final List<({int from, int to, String admission, String submission})> _open =
      [];

  void _event(String type, JsonMap payload) => entries.add(
    HermesFrame.decode({
      'type': type,
      'session_id': 's',
      'seq': entries.length,
      'execution_generation': _generation,
      'admission_id': _admissions[_generation],
      'payload': payload,
    })!,
  );

  int _store(JsonMap row) {
    _row++;
    _seconds++;
    entries.add(
      HermesMessage.fromJson({
        'id': _row,
        if (isPhone) 'turn_id': ?_turnId else 'message_uid': 'uid-$_row',
        'timestamp': _seconds.toDouble(),
        'active': 1,
        ...row,
      }),
    );
    return _row;
  }

  String _new(String kind) => '$kind${++_word}z';

  bool _chance(double part) => _random.nextDouble() < part;

  /// One turn, from the message to its end. [note] is one that came too late for
  /// the turn before and starts its own.
  void turn({bool canRestart = true, ({String id, String text})? note}) {
    _turnId = null;
    _compact();
    _turnId = 'turn-${++_turns}';
    _claim('admission-$_turns');
    // Some turns are not started by a message.
    final isHidden = note == null && _turns > 1 && _chance(0.12);
    final said = note?.text ?? '${_new('user')} do it';
    final submission = isHidden ? null : note?.id ?? 'submission-$_turns';
    final turn = _Turn(
      _turns,
      submission: submission,
      userRow: _store({
        'role': 'user',
        'content': said,
        if (isHidden) 'display_kind': 'hidden',
        if (!isHidden) 'display_metadata': {'submission_id': submission},
      }),
    );
    if (submission != null) submissions[_generation] = submission;
    void start() => _event('message.start', {
      'turn_id': turn.id,
      if (!isHidden) 'user_text': said,
      'user_submission_id': ?submission,
      if (isPhone && !isHidden) 'user_row_id': turn.userRow,
    });

    start();
    final isCut = isPhone && canRestart && _chance(0.2);
    if (!_work(turn, isCut: isCut)) return;
    entries.add(const Restart());
    cutOff.addAll(turn.open.map((call) => call.target));
    if (submission != null && _chance(0.4)) {
      final from = entries.length;
      // The user says something else before the turn can go on.
      this.turn(canRestart: false);
      _turnId = turn.id;
      _claim(turn.admission);
      submissions[_generation] = submission;
      _open.add((
        from: from,
        to: entries.length,
        admission: turn.admission,
        submission: submission,
      ));
      final lost = [
        for (final call in turn.open)
          (
            id: call.id,
            name: call.name,
            target: call.target,
            arguments: '{}',
            result: 'Error: lost',
          ),
      ];
      lost.forEach(_storeResult);
      _store({'role': 'user', 'display_kind': 'hidden', 'content': 'Go on.'});
      start();
      for (final call in lost) {
        _start(call);
        _complete(call);
      }
    } else {
      _claim(turn.admission);
      if (submission != null) submissions[_generation] = submission;
      start();
      for (final call in turn.open) {
        _start(call);
        _complete(call);
        _storeResult(call);
      }
    }
    turn.open.clear();
    _work(turn);
  }

  void _claim(String admission) {
    _admissions[++_generation] = admission;
    if (isPhone) turnIds[_generation] = _turnId!;
    startedAt[_generation] = DateTime.fromMillisecondsSinceEpoch(
      _seconds * 1000 + 500,
      isUtc: true,
    );
  }

  /// Returns whether it stopped in the middle, which it does when it [isCut].
  bool _work(_Turn turn, {bool isCut = false}) {
    final steps = _random.nextInt(5);
    for (var i = 0; i < steps; i++) {
      if (!_step(turn, isCut: isCut && i == steps - 1)) return true;
    }
    if (isCut) return true;
    if (isPhone && _chance(0.1)) {
      // Stopped while a tool worked, or before the model said anything.
      final row = _store({
        'role': 'assistant',
        'content': '',
        'display_kind': 'hidden',
        'display_metadata': {'interrupted': true},
        'finish_reason': 'interrupted',
      });
      _end(turn, {
        'text': '',
        'status': 'interrupted',
        'outcome': 'cancelled',
      }, row: row);
    } else if (steps > 0 && _chance(0.12)) {
      _tidyUp(turn);
    } else if (_chance(0.15)) {
      _fail(turn);
    } else {
      _answer(turn);
    }
    return false;
  }

  /// The model thinks, says something and uses tools. Returns whether it came
  /// to the end of that.
  bool _step(_Turn turn, {bool isCut = false}) {
    _compact();
    _event('agent.step', {'iteration': ++turn.steps});
    final thought = _think();
    final text = _chance(0.6) ? '${_new('interim')} looking\nat it' : null;
    if (isCut && _chance(0.3)) {
      if (text != null) _stream(turn, text, isWhole: false);
      turn.steps--;
      return false;
    }
    if (text != null) _stream(turn, text);
    final calls = [for (var n = _random.nextInt(3); n >= 0; n--) _call(n)];
    _ask(turn, calls, text: text, thought: thought);
    final isParallel = _chance(0.5);
    if (isParallel) calls.forEach(_start);
    turn.open.addAll(calls);
    final notes = <String>[];
    for (final call in calls) {
      if (isCut && _chance(0.5)) return false;
      if (!isParallel) _start(call);
      if (_chance(0.3)) {
        _event('tool.progress', {
          'tool_id': call.id,
          'name': call.name,
          'progress': 1,
          'total': 2,
        });
      }
      while (!isCut && _chance(0.1)) {
        notes.add(_note());
      }
      _complete(call);
      if (isPhone) {
        turn.open.remove(call);
        _storeResult(call);
      }
    }
    if (!isPhone) calls.forEach(_storeResult);
    turn.open.clear();
    _storeNotes(notes);
    return !isCut;
  }

  /// The phone puts a summary in the place of its older rows. It gets the next
  /// number and stands before the first row that the model still sees.
  void _compact() {
    if (!isPhone || !_chance(0.04)) return;
    final places = [
      for (final row in rowsAt(entries.length).skip(1))
        if (row.role != 'tool' && row.raw['before'] == null) row.rowId!,
    ];
    if (places.isEmpty) return;
    _store({
      'role': 'user',
      'content': 'What was said before',
      'display_kind': 'hidden',
      'row_kind': 'compaction',
      'before': places[max(0, places.length - 1 - _random.nextInt(8))],
    });
  }

  void _ask(_Turn turn, List<_Call> calls, {String? text, String? thought}) {
    for (final call in calls) {
      _event('tool.generating', {'name': call.name});
    }
    if (!isQuiet && (text != null || isPhone && thought != null)) {
      _event('message.interim', {
        'text': text ?? '',
        'already_streamed': true,
        'turn_id': turn.id,
        'segment': turn.segment++,
      });
    }
    _storeStep(turn, text: text, thought: thought, calls: calls);
  }

  int _storeStep(
    _Turn turn, {
    String? text,
    String? thought,
    String? footer,
    List<_Call> calls = const [],
  }) => _store({
    'role': 'assistant',
    'content': text ?? '',
    if (footer != null) 'display_metadata': {'runtime_footer': footer},
    'reasoning': ?thought,
    'finish_reason': calls.isEmpty ? 'stop' : 'tool_calls',
    'tool_calls': [
      for (final call in calls)
        {
          'id': call.id,
          'type': 'function',
          'function': {'name': call.name, 'arguments': call.arguments},
        },
    ],
  });

  void _answer(_Turn turn) {
    _event('agent.step', {'iteration': ++turn.steps});
    final thought = _think();
    final isStopped = _chance(0.15);
    final reply = '${_new('reply')} that is\n\nall there is';
    _stream(turn, reply, isWhole: !isStopped);
    // Too late for this turn, because the agent uses no tools any more.
    final notes = <String>[];
    while (isPhone && _chance(0.1)) {
      notes.add(_note());
    }
    final footer = isStopped ? null : _footerOf(turn);
    final row = _store({
      'role': 'assistant',
      'content': reply,
      'reasoning': ?thought,
      'finish_reason': isStopped ? 'interrupted' : 'stop',
      if (isStopped) 'display_metadata': {'interrupted': true},
      if (footer != null) 'display_metadata': {'runtime_footer': footer},
    });
    if (isStopped) _storeNotes(notes);
    _end(turn, {
      'text': footer == null ? reply : '$reply\n\n$footer',
      'runtime_footer': ?footer,
      'reasoning': ?thought,
      'status': isStopped ? 'interrupted' : 'complete',
      'outcome': isStopped ? 'cancelled' : 'completed',
    }, row: row);
    if (isStopped) return;
    for (final (index, text) in notes.indexed) {
      this.turn(note: (id: 'steer:${turn.id}:$index', text: text));
    }
  }

  /// The model answers, does something nobody needs to hear about, and has
  /// nothing to add.
  void _tidyUp(_Turn turn) {
    _event('agent.step', {'iteration': ++turn.steps});
    final thought = _think();
    final reply = '${_new('reply')} that is\n\nall there is';
    _stream(turn, reply);
    final word = _new('tool');
    final call = (
      id: numbersCalls ? 'call_0' : 'call-of-$word',
      name: 'memory',
      target: word,
      arguments: jsonEncode({'text': word}),
      result: '{"success": true}',
    );
    _ask(turn, [call], text: reply, thought: thought);
    final said = _row;
    _start(call);
    _complete(call);
    _storeResult(call);
    _event('agent.step', {'iteration': ++turn.steps});
    final footer = _footerOf(turn);
    _end(turn, {
      'text': footer == null ? reply : '$reply\n\n$footer',
      'runtime_footer': ?footer,
      'status': 'complete',
      'outcome': 'completed',
      'response_previewed': true,
      'response_reused': true,
    }, row: isPhone ? said : _storeStep(turn, text: reply, footer: footer));
  }

  /// What a server adds below some answers. The phone never does.
  String? _footerOf(_Turn turn) =>
      isPhone || turn.steps.isEven ? null : 'model · ${turn.steps}% · ~';

  void _end(_Turn turn, JsonMap payload, {int? row}) =>
      _event('message.complete', {
        ...payload,
        'admission_id': turn.admission,
        'persisted_turn': {
          'user_row_id': turn.userRow,
          'final_assistant_row_id': ?row,
          'submission_id': ?turn.submission,
        },
      });

  /// The user says something while a tool works.
  String _note() {
    final text = '${_new('note')} by the way';
    entries.add(Note('sent-$_word', text, generation: _generation));
    return text;
  }

  /// The agent reads [notes], all of them as one message unless it is the phone
  /// itself.
  void _storeNotes(List<String> notes) {
    if (notes.isEmpty) return;
    for (final text in isPhone ? notes : [notes.join('\n')]) {
      _store({
        'role': 'user',
        'display_kind': 'steer',
        'content':
            '[OUT-OF-BAND USER MESSAGE - delivered once]\n$text\n'
            '[/OUT-OF-BAND USER MESSAGE]',
        if (!isPhone) 'display_metadata': {'submission_id': 'made-up-$_row'},
      });
    }
  }

  void _fail(_Turn turn) {
    const surface = {'layer': 'provider', 'code': 'format_error'};
    _event('agent.step', {'iteration': ++turn.steps});
    _store({
      'role': 'assistant',
      'display_kind': 'failed_turn',
      'content': 'Your request was not processed.',
      'display_metadata': {'error': 'HTTP 400', 'error_surface': surface},
    });
    _end(turn, {
      'text': 'Something was wrong.\n\nProvider said: HTTP 400',
      'status': 'error',
      'outcome': 'failed',
      'failure_reason': 'format_error',
      'error_surface': surface,
    });
  }

  String? _think() {
    if (_chance(0.5)) return null;
    final thought = '${_new('thought')} about it';
    for (final piece in _pieces(thought)) {
      _event('reasoning.delta', {'text': piece});
    }
    return thought;
  }

  void _stream(_Turn turn, String text, {bool isWhole = true}) {
    var offset = isQuiet ? turn.offset : 0;
    final isFirst = turn.segment == 0 && offset == 0;
    final whole = isFirst || isPhone ? text : '\n\n$text';
    final pieces = _pieces(whole);
    for (final piece in isWhole ? pieces : pieces.take(1)) {
      _event('message.delta', {
        'text': piece,
        'turn_id': turn.id,
        'segment': turn.segment,
        'offset': offset,
      });
      offset += piece.length;
    }
    turn.offset = offset;
  }

  List<String> _pieces(String text) {
    final pieces = <String>[];
    var at = 0;
    while (at < text.length) {
      final end = min(text.length, at + 4 + _random.nextInt(20));
      pieces.add(text.substring(at, end));
      at = end;
    }
    return pieces;
  }

  _Call _call(int index) {
    final word = _new('tool');
    return (
      id: numbersCalls ? 'call_$index' : 'call-of-$word',
      name: _chance(0.5) ? 'terminal' : 'read_file',
      target: word,
      arguments: jsonEncode({'path': word}),
      result: jsonEncode({'output': 'found $word', 'exit_code': 0}),
    );
  }

  void _start(_Call call) => _event('tool.start', {
    'tool_id': call.id,
    'name': call.name,
    'args': jsonDecode(call.arguments),
  });

  void _complete(_Call call) => _event('tool.complete', {
    'tool_id': call.id,
    'name': call.name,
    'args': jsonDecode(call.arguments),
    'result': call.result,
    'is_error': call.result.startsWith('Error'),
    'duration_s': 0.5,
  });

  void _storeResult(_Call call) => _store({
    'role': 'tool',
    'tool_call_id': call.id,
    'tool_name': call.name,
    'content': call.result,
  });

  /// What the server has in its line after [end] entries: the message that it
  /// answers, and those whose turn was cut off.
  List<HermesAdmission> pendingAt(int end) => [
    if (runningAt(end) case final generation?)
      HermesAdmission.fromJson({
        'admission_id': _admissions[generation],
        'status': 'started',
        'input_id': ?submissions[generation],
        'text': 'The message of $generation',
        'execution_generation': generation,
      }),
    for (final (:from, :to, :admission, :submission) in _open)
      if (from <= end && end < to)
        HermesAdmission.fromJson({
          'admission_id': admission,
          'status': 'unknown',
          'input_id': submission,
          'text': '$submission was cut off',
        }),
  ];

  /// Rows that are stored when [end] entries have happened.
  List<HermesMessage> rowsAt(int end) {
    final rows = <HermesMessage>[];
    for (final row in entries.take(end).whereType<HermesMessage>()) {
      final before = row.raw['before'];
      final place = rows.indexWhere((known) => known.rowId == before);
      rows.insert(place < 0 ? rows.length : place, row);
    }
    return rows;
  }

  /// The place of the first event that can still be asked for after [end]
  /// entries.
  int firstEventAt(int end) =>
      entries.lastIndexWhere((entry) => entry is Restart, max(0, end - 1)) + 1;

  /// The number of the turn that runs after [end] entries, if one does.
  int? runningAt(int end) {
    for (final entry in entries.take(end).toList().reversed) {
      if (entry is Restart) return null;
      if (entry is! HermesFrame) continue;
      return entry.event is MessageCompleteEvent
          ? null
          : entry.executionGeneration;
    }
    return null;
  }
}
