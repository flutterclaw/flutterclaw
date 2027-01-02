import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/channel_event.dart';
import '../adapter/thread_history.dart';

/// A kind of channel whose service is the test.
///
/// ```dart
/// final telegram = FakeChannel();
/// final hub = LocalChannelHub(runtime, kinds: [telegram], http: client);
/// await hub.configure('telegram', secrets: {'token': 'good'});
/// await telegram.connected;
/// await telegram.receive('Hello', from: 'ana');
/// ```
final class FakeChannel implements ChannelKind {
  FakeChannel({
    this.id = 'telegram',
    this.name = 'Telegram',
    this.traits = const ChannelTraits(
      canSync: true,
      changes: {...MessageAct.values},
    ),
    this.account = const ChannelAccount(id: 'bot', name: '@bot'),
    this.fields = const [
      ChannelField(key: 'token', label: 'Bot token', isSecret: true),
      ChannelField(key: 'server', label: 'Server', isRequired: false),
    ],
  });

  @override
  final String id;
  @override
  final String name;

  @override
  ChannelTraits traits;

  /// The account the token belongs to.
  ChannelAccount account;

  @override
  final List<ChannelField> fields;

  /// Set it to refuse the settings.
  ChannelProblem? verifyProblem;

  /// Set it to have the kind fail to open, as a mistake in it would.
  Error? openError;

  /// Runs while settings are checked.
  Future<void> Function()? onVerify;

  /// Setups that were checked, and those that were opened.
  final List<ChannelSetup> verified = [];
  final List<ChannelSetup> opened = [];

  /// Everything that went out, in order, such as `send 42: Hello`. The other
  /// lists hold the same in detail.
  final List<String> log = [];
  final List<OutgoingMessage> sent = [];

  /// The messages marked as seen.
  final List<String> seen = [];

  /// The preview each message of [sent] completed.
  final List<String?> sentPreviews = [];
  final List<({String id, DeliveryTarget target, String text})> previews = [];
  final List<FakeQuestion> questions = [];
  int typingCount = 0;

  /// Requests in progress by chat, and the most there ever were at once.
  final Map<String, int> _busy = {};
  int mostAtOnce = 0;

  /// Answers for the requests of the core. Null means success. A [Future] that
  /// stays open holds the request back.
  Future<SendOutcome> Function(OutgoingMessage message, CancelToken cancel)?
  onSend;

  /// Changes of messages, such as `edit 42 s1: Hello`, are in [log] too.
  final List<OutgoingMessage> changed = [];
  Future<void> Function(String text)? onPreview;
  Future<void> Function()? onTyping;

  /// Runs when the question is visible already.
  Future<void> Function()? onAsk;

  /// Says whether the chat with an id is private. All are without it.
  Future<bool> Function(String chatId)? isPrivate;

  /// Set it to have the next connections fail right away.
  ChannelProblem? connectProblem;

  /// Runs while a sync is in progress, instead of delivering [waiting].
  Future<void> Function(ChannelLink link, CancelToken cancel)? onSync;

  /// What stands above in a thread, and how often that was asked.
  Future<List<EarlierMessage>> Function(MessageReceived message)? onEarlier;
  int threadsRead = 0;

  /// Events a sync delivers.
  final List<ChannelEvent> waiting = [];

  /// Runs before a connection that was stopped is over for the core.
  Future<void> Function()? onStop;

  int connections = 0;

  /// How often the core asked whether the connection is alive.
  int checks = 0;
  int _ids = 0;
  _FakeRun? _run;
  Completer<void> _connected = Completer();

  bool get isRunning => _run != null;

  /// Completes when a connection works.
  Future<void> get connected => _connected.future;

  /// The link of the running connection.
  ChannelLink get link =>
      _run?.link ?? (throw StateError('The channel is not connected'));

  @override
  Future<ChannelAccount> verify(ChannelSetup setup, CancelToken cancel) async {
    verified.add(setup);
    await onVerify?.call();
    if (verifyProblem case final problem?) throw problem;
    return account;
  }

  @override
  ChannelAdapter open(ChannelSetup setup) {
    if (openError case final error?) throw error;
    opened.add(setup);
    return _FakeAdapter(this);
  }

  /// The process ends: nothing that is asked of the adapters opened so far
  /// reaches the service any more.
  void cutOff() => _life++;
  int _life = 0;

  /// Ends the connection as the service would.
  void fail(ChannelProblem problem) {
    if (_run?.end case final end? when !end.isCompleted) {
      end.completeError(problem);
    }
  }

  /// Hands [event] over. Completes when the core has stored it.
  Future<void> deliver(ChannelEvent event) => link.receive(event);

  String nextId() => 'e${++_ids}';

  /// Hands over a message. In a direct chat, the chat has the id of the sender.
  Future<void> receive(
    String text, {
    String from = 'ana',
    String? group,
    String? thread,
    String? id,
    DateTime? at,
    bool isForUs = true,
    bool isForOthers = false,
    String? messageId,
    List<IncomingFile> files = const [],
    QuotedMessage? quoted,
    List<ForwardedMessage> forwarded = const [],
  }) => deliver(
    message(
      text,
      from: from,
      group: group,
      thread: thread,
      id: id,
      at: at,
      isForUs: isForUs,
      isForOthers: isForOthers,
      messageId: messageId,
      files: files,
      quoted: quoted,
      forwarded: forwarded,
    ),
  );

  MessageReceived message(
    String text, {
    String from = 'ana',
    String? group,
    String? thread,
    String? id,
    DateTime? at,
    bool isForUs = true,
    bool isForOthers = false,
    bool isBot = false,
    List<IncomingFile> files = const [],
    QuotedMessage? quoted,
    List<ForwardedMessage> forwarded = const [],
    String? messageId,
  }) => MessageReceived(
    id: id ?? nextId(),
    messageId: messageId,
    chat: chat(from: from, group: group, thread: thread),
    sender: SenderRef(id: from, name: 'Name of $from', isBot: isBot),
    at: at ?? DateTime.now().toUtc(),
    text: text,
    isForUs: isForUs,
    isForOthers: isForOthers,
    files: files,
    quoted: quoted,
    forwarded: forwarded,
  );

  static ChatRef chat({String from = 'ana', String? group, String? thread}) =>
      ChatRef(
        id: group ?? from,
        kind: group == null ? ChatKind.direct : ChatKind.group,
        threadId: thread,
        title: group == null ? null : 'Group $group',
      );

  /// Taps the button called [label] of the latest question.
  Future<void> press(String label, {String from = 'ana', String? group}) {
    final question = questions.last;
    return deliver(
      ButtonPressed(
        id: nextId(),
        chat: chat(from: from, group: group),
        sender: SenderRef(id: from),
        at: DateTime.now().toUtc(),
        value: question.buttons
            .firstWhere((button) => button.label == label)
            .value,
        messageId: question.id,
      ),
    );
  }

  Future<T> _request<T>(String chatId, Future<T> Function() body) async {
    final now = _busy.update(chatId, (count) => count + 1, ifAbsent: () => 1);
    if (now > mostAtOnce) mostAtOnce = now;
    try {
      return await body();
    } finally {
      _busy.update(chatId, (count) => count - 1);
    }
  }
}

/// A question with buttons, as the chat shows it.
final class FakeQuestion {
  FakeQuestion(this.id, this.target, this.text, this.buttons);

  final String id;
  final DeliveryTarget target;
  final String text;
  final List<ChannelButton> buttons;

  /// What stands there now that it is over.
  String? closedWith;
}

final class _FakeRun {
  _FakeRun(this.link);

  final ChannelLink link;
  final Completer<void> end = Completer();
}

final class _FakeAdapter
    implements
        ChannelAdapter,
        ChannelReactions,
        ChannelChanges,
        ChecksConnection,
        KnowsChats,
        ReadsThreads {
  _FakeAdapter(this._channel) : _life = _channel._life;

  final FakeChannel _channel;
  final int _life;

  Future<T> _request<T>(
    String chatId,
    CancelToken cancel,
    Future<T> Function() body,
  ) => _life == _channel._life
      ? _channel._request(chatId, body)
      : cancel.race(Completer<T>().future);

  @override
  Future<void> checkConnection() async => _channel.checks++;

  @override
  Future<List<EarlierMessage>> earlierThan(
    MessageReceived message, {
    required CancelToken cancel,
  }) async {
    _channel.threadsRead++;
    return cancel.race(
      _channel.onEarlier?.call(message) ?? Future.value(const []),
    );
  }

  @override
  Future<bool> isPrivate(String chatId, {required CancelToken cancel}) =>
      _channel.isPrivate?.call(chatId) ?? Future.value(true);

  @override
  Future<void> run(ChannelLink link, CancelToken cancel) async {
    if (_channel._run != null) throw StateError('Two connections at once');
    _channel.connections++;
    if (_channel.connectProblem case final problem?) throw problem;
    final run = _channel._run = _FakeRun(link);
    link.connected(_channel.account);
    if (!_channel._connected.isCompleted) _channel._connected.complete();
    try {
      await cancel.race(run.end.future);
    } on CancelledException {
      _end(run);
      await _channel.onStop?.call();
    } finally {
      _end(run);
    }
  }

  void _end(_FakeRun run) {
    if (!identical(_channel._run, run)) return;
    _channel
      .._run = null
      .._connected = Completer();
  }

  @override
  Future<void> sync(ChannelLink link, CancelToken cancel) async {
    _channel.log.add('sync');
    if (_channel.onSync case final body?) return body(link, cancel);
    final events = [..._channel.waiting];
    await Future.wait(events.map(link.receive));
    _channel.waiting.removeWhere(events.contains);
  }

  @override
  Future<SendOutcome> send(
    OutgoingMessage message, {
    String? preview,
    required CancelToken cancel,
  }) => _request(message.target.chatId, cancel, () async {
    final outcome =
        await _channel.onSend?.call(message, cancel) ??
        SendSucceeded([preview ?? 'm${_channel._ids++}']);
    if (outcome is SendSucceeded) {
      _channel
        ..sent.add(message)
        ..sentPreviews.add(preview)
        ..log.add('send ${message.target.chatId}: ${message.text}');
    }
    return outcome;
  });

  @override
  Future<String?> showPreview(
    DeliveryTarget target,
    String text, {
    String? current,
    required CancelToken cancel,
  }) => _request(target.chatId, cancel, () async {
    await _channel.onPreview?.call(text);
    final id = current ?? 'p${_channel.previews.length + 1}';
    _channel
      ..previews.add((id: id, target: target, text: text))
      ..log.add('preview $id: $text');
    return id;
  });

  @override
  Future<void> dropPreview(
    DeliveryTarget target,
    String preview, {
    required CancelToken cancel,
  }) => _request(
    target.chatId,
    cancel,
    () async => _channel.log.add('drop $preview'),
  );

  @override
  Future<void> showTyping(
    DeliveryTarget target, {
    required CancelToken cancel,
  }) => _request(target.chatId, cancel, () async {
    await _channel.onTyping?.call();
    _channel.typingCount++;
  });

  @override
  Future<SendOutcome> change(
    OutgoingMessage message, {
    required CancelToken cancel,
  }) => _request(message.target.chatId, cancel, () async {
    final change = message.change!;
    final what = change.sign.isEmpty ? message.text : change.sign;
    _channel
      ..changed.add(message)
      ..log.add(
        '${change.act.name} ${message.target.chatId} ${change.ids.join(' ')}: '
        '$what',
      );
    return SendSucceeded(
      change.act == MessageAct.react
          ? [if (change.sign.isNotEmpty) change.sign]
          : change.ids,
    );
  });

  @override
  Future<void> markSeen(
    DeliveryTarget target,
    String messageId, {
    required CancelToken cancel,
  }) => _request(target.chatId, cancel, () async {
    _channel.seen.add(messageId);
  });

  @override
  Future<String> ask(
    DeliveryTarget target,
    String text,
    List<ChannelButton> buttons, {
    required CancelToken cancel,
  }) => _request(target.chatId, cancel, () async {
    final id = 'q${_channel.questions.length + 1}';
    _channel
      ..questions.add(FakeQuestion(id, target, text, buttons))
      ..log.add('ask $id');
    await _channel.onAsk?.call();
    return id;
  });

  @override
  Future<void> closeQuestion(
    DeliveryTarget target,
    String messageId,
    String text, {
    required CancelToken cancel,
  }) => _request(target.chatId, cancel, () async {
    for (final question in _channel.questions) {
      if (question.id == messageId) question.closedWith = text;
    }
    _channel.log.add('close $messageId');
  });
}
