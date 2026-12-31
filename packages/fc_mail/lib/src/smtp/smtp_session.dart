import 'dart:convert';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';

import '../mail_failure.dart';
import '../net/mail_network.dart';
import '../net/mail_server.dart';
import '../net/mail_socket.dart';
import '../net/xoauth2.dart';
import '../sign_in_failure.dart';

typedef _Reply = ({int code, List<String> lines});

/// Hands mail in at a server (RFC 5321), for somebody who is signed in.
///
/// Every method throws a [MailFailure] or a [CancelledException].
final class SmtpSession {
  SmtpSession._(this._socket, this._cancel, this._patience) {
    _stopListening = _cancel.onCancel((_) {
      // Too late to take back: the answer is waited for.
      if (!_isHandedOver) _socket.destroy();
    });
  }

  final MailSocket _socket;
  final CancelToken _cancel;
  final Duration _patience;
  late final void Function() _stopListening;
  bool _isHandedOver = false;

  /// What the server can do, in capitals, with what stands behind it.
  Map<String, String> _can = const {};

  static Future<SmtpSession> open(
    MailServer server, {
    required String user,
    required String password,
    bool isToken = false,
    required CancelToken cancel,
    MailNetwork network = const MailNetwork(),
  }) async {
    final session = SmtpSession._(
      await network.open(server, cancel),
      cancel,
      network.deliveryTime,
    );
    try {
      await session._do(() async {
        await session._greet(server);
        await session._signIn(user, password, isToken: isToken);
      });
      return session;
    } on Object {
      session._stopListening();
      session._socket.destroy();
      rethrow;
    }
  }

  Future<T> _do<T>(Future<T> Function() body) async {
    try {
      _cancel.throwIfCancelled();
      return await body();
    } on MailFailure catch (failure) {
      if (!failure.isUnknown) _cancel.throwIfCancelled();
      rethrow;
    }
  }

  Future<void> _greet(MailServer server) async {
    final greeting = await _read();
    if (greeting.code != 220) {
      throw MailFailure(
        greeting.code >= 400 && greeting.code < 500
            ? MailProblem.tryLater
            : MailProblem.refused,
        says: greeting.lines.join(' '),
      );
    }
    await _hello();
    if (!server.startsPlain) return;
    if (!_can.containsKey('STARTTLS')) {
      throw MailFailure(MailProblem.noEncryption);
    }
    if ((await _ask('STARTTLS')).code != 220) {
      throw MailFailure(MailProblem.noEncryption);
    }
    await _socket.encrypt();
    // What was said before the encryption counts for nothing.
    await _hello();
  }

  /// The name of this phone is nobody's business, so it gives an address that
  /// every machine has.
  Future<void> _hello() async {
    final reply = await _ask('EHLO [127.0.0.1]');
    if (reply.code != 250) {
      throw MailFailure(MailProblem.notUnderstood, says: reply.lines.join(' '));
    }
    _can = {
      for (final line in reply.lines.skip(1))
        if (line.trim().split(RegExp('[ =]')) case [final name, ...final rest])
          name.toUpperCase(): rest.join(' ').toUpperCase(),
    };
  }

  Future<void> _signIn(
    String user,
    String password, {
    required bool isToken,
  }) async {
    final ways = (_can['AUTH'] ?? '').split(' ');
    var reply = (code: 0, lines: const <String>[]);
    if (isToken) {
      reply = await _ask('AUTH XOAUTH2 ${xoauth2(user, password)}');
      // A refusal is explained first and wants an empty line.
      if (reply.code == 334) reply = await _ask('');
    } else if (ways.contains('PLAIN')) {
      reply = await _ask(
        'AUTH PLAIN '
        '${base64.encode(utf8.encode('\u0000$user\u0000$password'))}',
      );
    } else if (ways.contains('LOGIN')) {
      final asked = await _ask('AUTH LOGIN');
      if (asked.code != 334) throw signInFailure(asked.lines.join(' '));
      final next = await _ask(base64.encode(utf8.encode(user)));
      if (next.code != 334) throw signInFailure(next.lines.join(' '));
      reply = await _ask(base64.encode(utf8.encode(password)));
    } else {
      throw MailFailure(MailProblem.passwordsRefused);
    }
    if (reply.code != 235) throw signInFailure(reply.lines.join(' '));
  }

  /// Hands [message] in for all [recipients], or for none of them.
  ///
  /// A failure that is [MailFailure.isUnknown] means that the server had all of
  /// it and did not say what became of it. After any other nothing was sent.
  Future<void> send({
    required String from,
    required List<String> recipients,
    required Uint8List message,
  }) => _do(() async {
    final body = dotStuffed(message);
    final most = int.tryParse(_can['SIZE'] ?? '') ?? 0;
    if (most > 0 && body.length > most) throw MailFailure(MailProblem.tooLarge);
    final size = _can.containsKey('SIZE') ? ' SIZE=${body.length}' : '';
    _expect(await _ask('MAIL FROM:<$from>$size'), 250);
    for (final recipient in recipients) {
      final reply = await _ask('RCPT TO:<$recipient>');
      if (reply.code != 250 && reply.code != 251) {
        if (reply.code < 500) _expect(reply, 250);
        throw MailFailure(
          MailProblem.refused,
          says: reply.lines.join(' '),
          recipient: recipient,
        );
      }
    }
    _expect(await _ask('DATA'), 354);
    // Without the line with the dot, the server throws all of it away.
    await _socket.write(body);
    _cancel.throwIfCancelled();
    _isHandedOver = true;
    final _Reply end;
    try {
      end = await _ask('.', patience: _patience);
    } on MailFailure catch (failure) {
      throw failure.asUnknown();
    } finally {
      _isHandedOver = false;
    }
    _expect(end, 250);
  });

  static void _expect(_Reply reply, int code) {
    if (reply.code == code) return;
    final text = reply.lines.join(' ');
    throw MailFailure(
      reply.code == 552 || text.contains('5.3.4')
          ? MailProblem.tooLarge
          : reply.code >= 400 && reply.code < 500
          ? MailProblem.tryLater
          : MailProblem.refused,
      says: text,
    );
  }

  Future<_Reply> _ask(String command, {Duration? patience}) async {
    await _socket.write(utf8.encode('$command\r\n'));
    return _read(patience);
  }

  static const int _maxLines = 200;

  Future<_Reply> _read([Duration? patience]) async {
    final lines = <String>[];
    while (true) {
      final line = utf8.decode(
        await _socket.readLine(maxBytes: 8192, patience: patience),
        allowMalformed: true,
      );
      final code = line.length < 3 ? null : int.tryParse(line.substring(0, 3));
      if (code == null || code < 200 || lines.length >= _maxLines) {
        throw MailFailure(MailProblem.notUnderstood);
      }
      lines.add(line.length > 4 ? line.substring(4) : '');
      if (line.length < 4 || line[3] != '-') return (code: code, lines: lines);
    }
  }

  /// Says goodbye without waiting for the answer, and closes the connection.
  Future<void> close() async {
    _stopListening();
    try {
      await _socket.write(utf8.encode('QUIT\r\n'));
    } on MailFailure {
      // It is closed already.
    }
    _socket.destroy();
  }
}

/// [message] with a dot more where a line begins with one, because a dot alone
/// is the end. It always ends with a line break.
Uint8List dotStuffed(Uint8List message) {
  final out = BytesBuilder(copy: false);
  var from = 0;
  for (var at = 0; at < message.length; at++) {
    if (message[at] == 0x2e && (at == 0 || message[at - 1] == 10)) {
      out
        ..add(Uint8List.sublistView(message, from, at))
        ..addByte(0x2e);
      from = at;
    }
  }
  out.add(Uint8List.sublistView(message, from));
  final isEnded = message.isNotEmpty && message.last == 10;
  if (!isEnded) out.add(const [13, 10]);
  return out.takeBytes();
}
