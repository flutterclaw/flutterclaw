import 'package:fc_client/fc_client.dart';

/// What became of the last thing the user said, as far as the chat tells.
final class Turn {
  Turn(this._chat);

  final ChatHandle _chat;

  /// The ids of the first and the last message of the conversation.
  String? _first;
  String? _last;

  /// Whether the agent was seen working on the last one.
  bool hasRun = false;

  /// The message or failure after which the user went on all the same.
  String? _settled;

  void begin(String messageId) {
    _first ??= messageId;
    _last = messageId;
    hasRun = false;
  }

  /// The user has seen that something went wrong, and goes on.
  void settle() => _settled = _failure ?? _last;

  void resend() {
    if (_last case final last?) _chat.resend(last);
  }

  /// Everything in the chat since the conversation began.
  List<TimelineItem> get items => _since(_first);

  List<TimelineItem> _since(String? id) {
    if (id == null) return const [];
    final items = _chat.timeline.value.items;
    final at = items.lastIndexWhere((item) => item.id == id);
    return at < 0 ? const [] : items.sublist(at + 1);
  }

  /// What the agent waits for, wherever it was asked.
  AskItem? get ask {
    for (final item in _chat.timeline.value.items.reversed) {
      if (item is AskItem &&
          (item.state is AskOpen || item.state is AskAnswering)) {
        return item;
      }
    }
    return null;
  }

  /// What the agent does at the moment.
  ToolStep? get step => _stepIn(items);

  /// The same, also for what was not said through [begin].
  ToolStep? get lastStep => _stepIn(_chat.timeline.value.items);

  static ToolStep? _stepIn(List<TimelineItem> items) {
    if (items.lastOrNull case Work(isRunning: true, :final entries)) {
      if (entries.lastOrNull case final ToolStep step) return step;
    }
    return null;
  }

  /// An answer is being written.
  bool get isWriting => items.any((item) => item is AgentReply && item.isLive);

  bool get _isSettled => _last == null || _settled == _last;

  /// Nothing more will come before the user says something.
  bool get isOver {
    if (_last == null) return true;
    if (_chat.details.value.isRunning) {
      hasRun = true;
      return false;
    }
    if (isWriting) return false;
    if (hasRun || _isSettled) return true;
    return _since(_last)
        .any((item) => item is AgentReply || item is ChatFailure);
  }

  /// The machine cannot be reached. The message is sent when it is back.
  bool get isWaiting => !_isSettled && _send is WaitingForMachine;

  bool get isNotSent => !_isSettled && _send is NotSent;

  /// What the machine wants to know before it takes the message, for example
  /// about a model that costs a lot. Sending again would agree to it.
  String? get question => switch (_send) {
    NotSent(:final trouble) when !_isSettled => trouble.question,
    _ => null,
  };

  /// The turn ended without an answer.
  bool get hasFailed {
    if (!_isSettled && _send is Uncertain) return true;
    final failure = _failure;
    return failure != null && failure != _settled && isOver;
  }

  String? get _failure => switch (_since(_last).lastOrNull) {
    ChatFailure(:final id) => id,
    _ => null,
  };

  SendState? get _send {
    for (final item in _chat.timeline.value.items.reversed) {
      if (item is UserMessage && item.id == _last) return item.send;
    }
    return null;
  }
}
