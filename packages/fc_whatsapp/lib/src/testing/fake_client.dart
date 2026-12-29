import 'dart:async';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';

import '../api/client.dart';
import '../api/closed.dart';
import '../api/linking.dart';
import '../api/messages.dart';

/// A client whose server is the test.
///
/// ```dart
/// final client = FakeWhatsApp(account: FakeWhatsApp.sample);
/// await client.connected;
/// await client.receive('Hello', from: '34611111111');
/// expect(client.sent.single.message.text, 'Hello, Ana');
/// ```
final class FakeWhatsApp implements WhatsAppClient {
  FakeWhatsApp({this.account});

  static const WaAccount sample = WaAccount(
    id: WaChatId('34600000000@s.whatsapp.net'),
    number: '34600000000',
    name: 'Eva',
    aliases: {WaChatId('111111111111111@lid')},
  );

  @override
  WaAccount? account;

  /// Everything that other people could notice, in order, such as
  /// `send 34611111111@s.whatsapp.net: Hello`. The other lists hold it in detail.
  final List<String> log = [];
  final List<({WaChatId chat, WaOutgoing message})> sent = [];
  final List<WaMessageKey> read = [];

  /// Runs before a message counts as sent. Throw a [WaNotSent] to refuse it.
  Future<void> Function(WaChatId chat, WaOutgoing message)? onSend;

  /// Set it to have the next connections fail right away.
  WaClosed? connectProblem;

  /// Set it to have the next attempts to link fail right away.
  WaClosed? linkProblem;

  /// Runs while the server is told that the link is over.
  Future<void> Function(CancelToken cancel)? onUnlink;

  /// Messages that wait at the server for [fetch].
  final List<WaMessage> waiting = [];

  /// Content by the path of the file.
  final Map<String, Uint8List> files = {};
  List<WaGroup> knownGroups = const [];

  int connections = 0;

  /// How often somebody asked whether the connection is there.
  int checks = 0;

  /// Set it to have the connection die without a word: the next check finds out.
  bool isDead = false;
  int unlinks = 0;
  bool isClosed = false;
  int _ids = 0;
  _Run? _run;
  Completer<void> _connected = Completer();
  StreamController<WaLinkStep>? _linking;
  Completer<WaLinkWay> _asked = Completer();

  bool get isRunning => _run != null;
  bool get isLinking => _linking != null;

  /// Completes when [run] is connected.
  Future<void> get connected => _connected.future;

  /// Completes when somebody wants to link, with how.
  Future<WaLinkWay> get linkAsked => _asked.future;

  /// What the server says while somebody links.
  void linkStep(WaLinkStep step) => _linking!.add(step);

  /// The owner confirmed.
  void finishLink([WaAccount linked = sample]) {
    account = linked;
    _linking!.add(WaLinked(linked));
    unawaited(_endLink());
  }

  void failLink(WaClosed closed) {
    _linking!.addError(closed);
    unawaited(_endLink());
  }

  Future<void> _endLink() async {
    final linking = _linking;
    _linking = null;
    _asked = Completer();
    await linking?.close();
  }

  @override
  Stream<WaLinkStep> link(WaLinkWay way) {
    late final StreamController<WaLinkStep> steps;
    steps = StreamController(
      onListen: () {
        if (_run != null || _linking != null) {
          steps.addError(StateError('Two connections at once'));
          return;
        }
        if (linkProblem case final problem?) {
          steps.addError(problem);
          return unawaited(steps.close());
        }
        _linking = steps;
        _asked.complete(way);
      },
      onCancel: () {
        if (identical(_linking, steps)) {
          _linking = null;
          _asked = Completer();
        }
      },
    );
    return steps.stream;
  }

  @override
  Future<void> run(WaListener listener, CancelToken cancel) async {
    if (_run != null || _linking != null) {
      throw StateError('Two connections at once');
    }
    connections++;
    final now = account;
    if (now == null) throw const WaClosed(WaEnd.signedOut);
    if (connectProblem case final problem?) throw problem;
    final run = _run = _Run(listener);
    listener.onReady(now);
    if (!_connected.isCompleted) _connected.complete();
    try {
      await cancel.race(run.end.future);
    } finally {
      _run = null;
      _connected = Completer();
    }
  }

  /// Ends the connection as the server would.
  void drop(WaClosed closed) {
    if (closed.end == WaEnd.signedOut) account = null;
    _run?.end.completeError(closed);
  }

  @override
  Future<void> checkConnection() async {
    checks++;
    if (!isDead) return;
    isDead = false;
    drop(const WaClosed(WaEnd.lost, code: 408));
  }

  @override
  Future<void> fetch(WaListener listener, CancelToken cancel) async {
    log.add('fetch');
    final now = account;
    if (now == null) throw const WaClosed(WaEnd.signedOut);
    listener.onReady(now);
    final messages = [...waiting];
    await Future.wait(messages.map(listener.onMessage));
    waiting.removeWhere(messages.contains);
  }

  /// Hands [message] over. Completes when it is stored.
  Future<void> deliver(WaMessage message) => _run!.listener.onMessage(message);

  /// Hands over a message of somebody. In a direct chat, the chat is with them.
  Future<void> receive(
    String text, {
    required String from,
    WaChatId? group,
    String? name,
    Set<WaChatId> aliases = const {},
    List<WaFile> files = const [],
    WaQuoted? quoted,
    Set<WaChatId> mentions = const {},
    bool isForwarded = false,
    String? id,
    DateTime? at,
  }) {
    final sender = WaChatId.ofNumber(from);
    return deliver(
      WaMessage(
        key: WaMessageKey(
          chat: group ?? sender,
          id: id ?? nextId(),
          sender: sender,
        ),
        at: at ?? DateTime.now().toUtc(),
        senderName: name,
        senderAliases: aliases,
        text: text,
        files: files,
        quoted: quoted,
        mentions: mentions,
        isForwarded: isForwarded,
      ),
    );
  }

  /// Hands over what the owner wrote on another device, to themselves unless
  /// [to] is somebody else.
  Future<void> ownerWrites(
    String text, {
    WaChatId? to,
    List<WaFile> files = const [],
    WaQuoted? quoted,
    bool isForwarded = false,
    bool isFromThisDevice = false,
    bool isFromAgent = false,
    String? id,
    DateTime? at,
  }) {
    final own = account!;
    return deliver(
      WaMessage(
        key: WaMessageKey(
          chat: to ?? own.id,
          id: id ?? nextId(),
          sender: own.id,
          isOurs: true,
        ),
        at: at ?? DateTime.now().toUtc(),
        senderName: own.name,
        senderAliases: own.aliases,
        text: text,
        files: files,
        quoted: quoted,
        isForwarded: isForwarded,
        isFromThisDevice: isFromThisDevice,
        isFromAgent: isFromAgent,
      ),
    );
  }

  String nextId() => 'M${++_ids}';

  void _requireRun() {
    if (_run == null) throw const WaNotSent(WaRefusal.offline);
  }

  @override
  Future<WaSent> send(
    WaChatId chat,
    WaOutgoing message, {
    required CancelToken cancel,
  }) async {
    _requireRun();
    if (isDead) throw const WaNotSent(WaRefusal.unknown);
    await onSend?.call(chat, message);
    cancel.throwIfCancelled();
    sent.add((chat: chat, message: message));
    log.add('send ${chat.value}: ${message.text}');
    return WaSent(
      key: WaMessageKey(
        chat: chat,
        id: message.id,
        sender: account!.id,
        isOurs: true,
      ),
      at: DateTime.now().toUtc(),
    );
  }

  @override
  Future<void> react(
    WaMessageKey message,
    String emoji, {
    required CancelToken cancel,
  }) async {
    _requireRun();
    log.add('react ${message.chat.value} ${message.id}: $emoji');
  }

  @override
  Future<void> edit(
    WaChatId chat,
    String id,
    String text, {
    required CancelToken cancel,
  }) async {
    _requireRun();
    log.add('edit ${chat.value} $id: $text');
  }

  @override
  Future<void> revoke(
    WaChatId chat,
    String id, {
    required CancelToken cancel,
  }) async {
    _requireRun();
    log.add('revoke ${chat.value} $id');
  }

  @override
  Future<void> showTyping(WaChatId chat, {bool isRecording = false}) async {
    _requireRun();
    log.add('typing ${chat.value}');
  }

  @override
  Future<void> markRead(List<WaMessageKey> messages) async {
    _requireRun();
    read.addAll(messages);
    for (final message in messages) {
      log.add('read ${message.chat.value} ${message.id}');
    }
  }

  @override
  Stream<Uint8List> download(WaFile file, CancelToken cancel) async* {
    final content = files[file.path];
    if (content == null) throw const WaFileGone();
    yield content;
  }

  @override
  Future<List<WaGroup>> groups(CancelToken cancel) async => knownGroups;

  @override
  Future<void> unlink(CancelToken cancel) async {
    unlinks++;
    try {
      await onUnlink?.call(cancel);
    } finally {
      account = null;
    }
  }

  @override
  Future<void> close() async {
    isClosed = true;
    await _endLink();
    if (_run?.end case final end? when !end.isCompleted) {
      end.completeError(const WaClosed(WaEnd.lost));
    }
  }
}

final class _Run {
  _Run(this.listener) {
    // Nobody waits for it between two turns of the loop.
    end.future.ignore();
  }

  final WaListener listener;
  final Completer<void> end = Completer();
}
