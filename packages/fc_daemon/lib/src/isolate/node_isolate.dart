import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

import '../host/host_proxy.dart';
import '../local_node.dart';
import 'remote.dart';

final Logger _log = Logger('fc.node');

/// The agent of this phone, in an isolate of its own, so that neither can make
/// the other wait: a long answer never drops a frame, and a slow frame never
/// delays a client.
final class NodeIsolate {
  NodeIsolate._({
    required this._isolate,
    required this._node,
    required this._host,
    required this._link,
    required this._ports,
  });

  /// Starts the isolate and completes when the agent is ready. Fails with the
  /// error of [LocalNode.start].
  ///
  /// [host] is used from this isolate only. [llm] is for tests and must be a
  /// function that captures nothing.
  static Future<NodeIsolate> start(
    NodeOptions options, {
    required HostServices host,
    LlmBackendFactory? llm,
  }) async {
    final server = RemoteServer<HostServices>(host);
    final link = IsolateLink.listen();
    final answer = Completer<Object?>();
    late final RawReceivePort answers;
    answers = RawReceivePort((Object? message) {
      if (!answer.isCompleted) answer.complete(message);
    }, 'fc.node.start');
    final logs = RawReceivePort(_onLog, 'fc.node.log');
    final ports = [answers, logs];

    Isolate? isolate;
    try {
      isolate = await Isolate.spawn(
        _main,
        _Start(
          options: options,
          llm: llm,
          host: server.port,
          link: link.sendPort,
          answer: answers.sendPort,
          log: logs.sendPort,
          logLevel: Logger.root.level,
        ),
        debugName: 'agent',
        errorsAreFatal: false,
        onError: logs.sendPort,
        // Without an answer, null: the isolate ended.
        onExit: answers.sendPort,
      );
      switch (await answer.future) {
        case _Started(:final node):
          return NodeIsolate._(
            isolate: isolate,
            node: Remote(node),
            host: server,
            link: link,
            ports: ports,
          );
        case _Failed(:final error, :final stack):
          Error.throwWithStackTrace(error, StackTrace.fromString(stack));
        case _:
          throw const RemoteGone();
      }
    } on Object {
      isolate?.kill(priority: Isolate.immediate);
      for (final port in ports) {
        port.close();
      }
      await link.close();
      await server.close();
      rethrow;
    }
  }

  final Isolate _isolate;
  final Remote<LocalNode> _node;
  final RemoteServer<HostServices> _host;
  final IsolateLink _link;
  final List<RawReceivePort> _ports;
  Future<void>? _closing;

  /// Runs [task] in the isolate of the agent and returns its result. See
  /// [Remote] for what the function may use.
  Future<R> run<R>(FutureOr<R> Function(LocalNode node) task) =>
      _node.run(task);

  /// Follows a stream of the agent's isolate, such as one made with
  /// [following].
  Stream<R> watch<R>(Stream<R> Function(LocalNode node) source) =>
      _node.watch(source);

  /// A connection that speaks the protocol of Hermes with the permissions of
  /// the owner.
  MessageSocket openSocket() => _link.open('hermes');

  /// Sends requests to the REST interface, with the permissions of the owner.
  late final HttpRequester http = _NodeRequester(_node);

  /// Lets the agent finish for up to [grace], then ends the isolate.
  Future<void> close({Duration grace = const Duration(seconds: 3)}) =>
      _closing ??= _close(grace);

  Future<void> _close(Duration grace) async {
    try {
      await _shutDown(_node, grace).timeout(grace + const Duration(seconds: 3));
    } on Object catch (error, stack) {
      _log.warning('The agent did not close cleanly', error, stack);
    }
    _node.close();
    await _link.close();
    _isolate.kill(priority: Isolate.immediate);
    await _host.close();
    for (final port in _ports) {
      port.close();
    }
  }

  static Future<void> _shutDown(Remote<LocalNode> node, Duration grace) =>
      node.run((n) => n.close(grace: grace));

  static void _onLog(Object? message) {
    switch (message) {
      case _LogLine(:final logger, :final level, :final text):
        Logger(logger).log(level, text);
      // An uncaught error of the isolate, as two texts.
      case [final Object? error, final Object? stack]:
        _log.severe(
          'Uncaught error in the agent: ${redactSecrets('$error')}',
          null,
          StackTrace.fromString('${stack ?? ''}'),
        );
    }
  }
}

/// Entry point of the isolate.
Future<void> _main(_Start start) async {
  Logger.root
    ..level = start.logLevel
    ..onRecord.listen((record) {
      final error = record.error == null ? '' : ': ${record.error}';
      final stack = record.stackTrace == null ? '' : '\n${record.stackTrace}';
      start.log.send(
        _LogLine(
          record.loggerName,
          record.level,
          redactSecrets('${record.message}$error$stack'),
        ),
      );
    });
  try {
    final node = await LocalNode.start(
      start.options,
      host: await HostProxy.connect(Remote(start.host)),
      llm: start.llm,
    );
    IsolateLink.attach(start.link).incoming.listen(node.gateway.serveApp);
    start.answer.send(_Started(RemoteServer(node).port));
  } on Object catch (error, stack) {
    try {
      start.answer.send(_Failed(error, '$stack'));
    } on ArgumentError {
      start.answer.send(_Failed(RemoteError('$error'), '$stack'));
    }
  }
}

final class _Start {
  const _Start({
    required this.options,
    required this.llm,
    required this.host,
    required this.link,
    required this.answer,
    required this.log,
    required this.logLevel,
  });

  final NodeOptions options;
  final LlmBackendFactory? llm;
  final SendPort host;
  final SendPort link;
  final SendPort answer;
  final SendPort log;
  final Level logLevel;
}

final class _Started {
  const _Started(this.node);

  final SendPort node;
}

final class _Failed {
  const _Failed(this.error, this.stack);

  final Object error;
  final String stack;
}

final class _LogLine {
  const _LogLine(this.logger, this.level, this.text);

  final String logger;
  final Level level;
  final String text;
}

/// Everything of a reply but its stream.
@immutable
final class _Head {
  const _Head(this.status, this.headers, this.body, {required this.hasStream});

  final int status;
  final Map<String, String> headers;
  final Uint8List body;
  final bool hasStream;
}

final class _NodeRequester implements HttpRequester {
  const _NodeRequester(this._node);

  final Remote<LocalNode> _node;

  @override
  Future<HttpReply> send(HttpCall call) {
    final reply = Completer<HttpReply>();
    late final StreamSubscription<Object> events;
    // Closed when the events end.
    // ignore: close_sinks
    final body = StreamController<List<int>>(
      onListen: () => events.resume(),
      onPause: () => events.pause(),
      onResume: () => events.resume(),
      onCancel: () => events.cancel(),
    );
    void take(Object event) {
      switch (event) {
        case final _Head head when head.hasStream:
          // Nothing more is read before somebody listens.
          events.pause();
          reply.complete(
            HttpReply(head.status, headers: head.headers, stream: body.stream),
          );
        case final _Head head:
          reply.complete(
            HttpReply(head.status, headers: head.headers, body: head.body),
          );
        case final Uint8List chunk:
          body.add(chunk);
      }
    }

    events = _node
        .watch(_answer(call))
        .listen(
          take,
          onError: (Object error, StackTrace stack) => reply.isCompleted
              ? body.addError(error, stack)
              : reply.completeError(error, stack),
          onDone: () {
            if (!reply.isCompleted) reply.completeError(const RemoteGone());
            unawaited(body.close());
          },
        );
    return reply.future;
  }

  static Stream<Object> Function(LocalNode node) _answer(HttpCall call) =>
      (node) async* {
        final reply = await node.gateway.callFromApp(call);
        final stream = reply.stream;
        yield _Head(
          reply.status,
          reply.headers,
          reply.body,
          hasStream: stream != null,
        );
        if (stream != null) yield* stream.map(Uint8List.fromList);
      };

  @override
  void close() {}
}
