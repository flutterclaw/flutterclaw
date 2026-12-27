import 'dart:math';

/// A message by its row, with what has to be known about it later. It is one
/// number, because a conversation can have hundreds of thousands of them.
extension type const ReplayedMessage._(int _packed) {
  ReplayedMessage({
    required int row,
    required String role,
    required bool isShown,
    required bool hasText,
    required int toolCalls,
  }) : _packed =
           (row << _callBits | min(toolCalls, _mostCalls)) << _flagBits |
           (role == 'user' ? _user : 0) |
           (role == 'tool' ? _tool : 0) |
           (isShown ? _shown : 0) |
           (hasText ? _text : 0);

  /// Neither side said it.
  const ReplayedMessage.summary(int row)
    : _packed = row << _callBits + _flagBits;

  static const int _user = 1;
  static const int _tool = 2;
  static const int _shown = 4;
  static const int _text = 8;
  static const int _flagBits = 4;
  static const int _callBits = 16;
  static const int _mostCalls = (1 << _callBits) - 1;

  int get row => _packed >> _flagBits + _callBits;
  int get toolCalls => _packed >> _flagBits & _mostCalls;
  bool get isUser => _packed & _user != 0;
  bool get isTool => _packed & _tool != 0;

  /// Whether the user sees it as something that they or the agent said.
  bool get isShown => _packed & _shown != 0;
  bool get hasText => _packed & _text != 0;
}

/// Works out what version 1 left of one conversation when it took messages back
/// or summarized them.
///
/// Version 1 kept every message in the file and wrote down what happened as
/// numbers: how many messages it removed and how many were left, or the id of
/// the first one that is not summarized. The numbers are about what it had in
/// memory, and that was not always the conversation: whenever it read the file
/// again, messages that had been taken back returned, and later ones were
/// missing. So this replays both, the conversation to know what is left and the
/// memory to know which messages the numbers mean.
///
/// A step costs about as much as it removes, so the work grows with the length
/// of the conversation and not with its square.
final class ConversationReplay {
  /// Everything that was not taken back. The model sees the messages from
  /// [_start] on, and before them a summary of the others.
  final List<ReplayedMessage> _messages = [];
  int _start = 0;

  /// The summary the model sees.
  ReplayedMessage? _summary;
  final List<int> _formerSummaries = [];
  final List<int> _takenBack = [];
  int _shownCount = 0;
  int _toolCalls = 0;

  /// All messages in the file, and a hash of the id of each.
  final List<ReplayedMessage> _file = [];
  final List<int> _ids = [];

  /// What version 1 had in memory.
  List<ReplayedMessage> _memory = [];

  /// What decided about the memory when version 1 read the file: the last
  /// summary, the first message it kept, and how many the last rewind left.
  ReplayedMessage? _compaction;
  int _keptFrom = 0;
  int? _left;

  /// How many messages the file had at the last rewind or summary.
  int _settled = 0;

  int? _lastKept;
  int _summariesHere = 0;

  /// Rows that only the user still sees.
  Iterable<int> get summarized => _formerSummaries.followedBy(
    _messages.take(_start).map((message) => message.row),
  );

  /// Rows that nobody sees any more.
  Iterable<int> get takenBack => _takenBack;

  /// How many messages the user sees.
  int get shownCount => _shownCount;
  int get toolCalls => _toolCalls;

  /// The last message with text that the user sees.
  int? get lastShown => _lastRow((message) => message.isShown);

  /// The last answer with text that the user sees.
  int? get lastReply =>
      _lastRow((message) => message.isShown && !message.isUser);

  int? _lastRow(bool Function(ReplayedMessage message) test) {
    for (var i = _messages.length - 1; i >= 0; i--) {
      if (_messages[i].hasText && test(_messages[i])) return _messages[i].row;
    }
    return null;
  }

  void add(ReplayedMessage message, {required String? entryId}) {
    _write(message, entryId);
    _messages.add(message);
    if (message.isShown) _shownCount++;
    _toolCalls += message.toolCalls;
  }

  /// The conversation begins with a summary, stored as [row].
  void startWith(int row, {required String? entryId}) {
    final summary = ReplayedMessage.summary(row);
    _write(summary, entryId);
    _summary = summary;
  }

  void _write(ReplayedMessage message, String? entryId) {
    _file.add(message);
    _ids.add(_hash(entryId));
    _memory.add(message);
  }

  /// Takes back the last [removed] messages, after which [left] were left.
  void rewind({required int? left, required int? removed}) {
    if (left == null && removed == null) return;
    if (left != null && removed != null && _recall(left, removed)) {
      _takeBack(_memory.sublist(left));
      _memory.length = left;
    } else {
      _takeBack(_messages.sublist(_start + _guessCut(left, removed)));
      _memory = [?_summary, ..._messages.skip(_start)];
    }
    // A damaged number can be anything.
    _left = (left ?? _memory.length).clamp(0, _file.length);
    _settled = _file.length;
  }

  /// Makes [_memory] what it was before the rewind. Version 1 can have been
  /// started again since the last rewind or summary. Returns false when that
  /// does not explain the numbers either.
  bool _recall(int left, int removed) {
    bool fits(List<ReplayedMessage> memory) =>
        left >= 0 &&
        removed > 0 &&
        memory.length == left + removed &&
        // It always took back whole exchanges.
        memory[left].isUser;

    if (fits(_memory)) return true;
    final most = _mostRead;
    // Those that were written after the start.
    final later = most == null
        ? 0
        : (left + removed - most).clamp(0, _file.length - _settled);
    final end = _file.length - later;
    final memory = [..._read(end), ..._file.getRange(end, _file.length)];
    if (!fits(memory)) return false;
    _memory = memory;
    return true;
  }

  /// What version 1 took from the file when that had [end] messages.
  List<ReplayedMessage> _read(int end) {
    final all = [?_compaction, ..._file.getRange(_keptFrom, end)];
    final most = _mostRead;
    return most == null || all.length <= most ? all : all.sublist(0, most);
  }

  /// It never took more than the last rewind had left, and one for the summary,
  /// which it had counted already.
  int? get _mostRead => switch (_left) {
    null => null,
    final left => left + (_compaction == null ? 0 : 1),
  };

  /// Where to cut when the numbers do not fit. Version 1 also counted results
  /// that it made up for lost tool calls. The index counts from the first
  /// message the model sees.
  int _guessCut(int? left, int? removed) {
    final count = _messages.length - _start;
    final end = removed == null ? 0 : count - removed;
    // The summary is counted too.
    final start = left == null ? 0 : left - (_summary == null ? 0 : 1);
    // When neither is right, the one that takes back less.
    final wanted = removed != null && _isUser(end)
        ? end
        : left != null && _isUser(start)
        ? start
        : max(end, start);
    var cut = wanted.clamp(0, count);
    // It always began with a message of the user.
    while (cut < count && !_isUser(cut)) {
      cut++;
    }
    return cut;
  }

  bool _isUser(int index) =>
      index >= 0 &&
      index < _messages.length - _start &&
      _messages[_start + index].isUser;

  void _takeBack(List<ReplayedMessage> messages) {
    if (messages.isEmpty) return;
    final gone = messages.toSet();
    final first = messages.map((message) => message.row).reduce(min);
    var from = _messages.length;
    while (from > _start && _messages[from - 1].row >= first) {
      from--;
    }
    final last = _messages.sublist(from);
    _messages.length = from;
    var isGone = false;
    for (final message in last) {
      // An answer goes with its question, also when version 1 had not all of it
      // in memory.
      isGone = gone.contains(message) || isGone && !message.isUser;
      if (!isGone) {
        _messages.add(message);
        continue;
      }
      _takenBack.add(message.row);
      if (message.isShown) _shownCount--;
      _toolCalls -= message.toolCalls;
    }
  }

  /// Puts the summary that was stored as [row] in the place of everything before
  /// the message [firstKept]. When that is unknown, everything so far was
  /// summarized.
  ///
  /// Returns the position the row needs to come before the kept messages, or
  /// null when there are none and it is in its place.
  double? compact(int row, {required String? firstKept}) {
    _keptFrom = _find(firstKept) ?? _file.length;
    final former = _summary;
    _summary = _compaction = ReplayedMessage.summary(row);
    _memory = _read(_file.length);
    _settled = _file.length;

    final count = _messages.length - _start;
    var cut = max(count - (_file.length - _keptFrom), 0);
    // A result stays with its call.
    while (cut > 0 && cut < count && _messages[_start + cut].isTool) {
      cut--;
    }
    if (former != null) _formerSummaries.add(former.row);
    _start += cut;
    if (cut == count) return null;
    final kept = _messages[_start].row;
    _summariesHere = kept == _lastKept ? _summariesHere + 1 : 0;
    _lastKept = kept;
    // After an earlier summary at the same place.
    return kept - 1 / (2 + _summariesHere);
  }

  /// Index of the message [id] in the file. A summary never keeps messages from
  /// before those that the last one kept.
  int? _find(String? id) {
    if (id == null) return null;
    final hash = _hash(id);
    for (var i = _ids.length - 1; i >= _keptFrom; i--) {
      if (_ids[i] == hash) return i;
    }
    return null;
  }

  /// FNV-1a. The ids themselves would take most of the memory.
  static int _hash(String? id) {
    if (id == null) return -1;
    var hash = 0x811c9dc5;
    var high = 0x01000193;
    for (final unit in id.codeUnits) {
      hash = (hash ^ unit) * 0x01000193 & 0xffffffff;
      high = (high ^ unit) * 0x5bd1e995 & 0xffffffff;
    }
    // Small enough to be stored without a box.
    return hash << 30 ^ high;
  }
}
