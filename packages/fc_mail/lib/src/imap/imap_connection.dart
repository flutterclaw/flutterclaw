import 'dart:convert';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';

import '../mail_failure.dart';
import '../net/mail_network.dart';
import '../net/mail_server.dart';
import '../net/mail_socket.dart';
import 'imap_values.dart';

/// One answer that belongs to no command by itself.
final class ImapAnswer {
  const ImapAnswer(this.name, {this.number, this.values = const [], this.text});

  /// `FETCH`, `LIST`, `OK` and so on, in capitals.
  final String name;

  /// The number in front of it, such as the one of a message.
  final int? number;
  final List<Object?> values;

  /// What a status says to people, with its code in brackets in front.
  final String? text;

  /// The values of the code in brackets, such as `[UIDNEXT 4392]`.
  List<Object?> get code => codeIn(text);

  static List<Object?> codeIn(String? text) {
    final match = RegExp(r'^\[([^\]]*)\]').firstMatch(text ?? '');
    return match == null
        ? const []
        : ImapValues([utf8.encode(match[1]!)]).rest();
  }
}

/// How a command ended.
final class ImapReply {
  const ImapReply(this.status, this.text, this.answers);

  /// `OK`, `NO` or `BAD`.
  final String status;
  final String text;

  /// What came before the end, in order.
  final List<ImapAnswer> answers;

  bool get isOk => status == 'OK';

  Iterable<ImapAnswer> named(String name) =>
      answers.where((answer) => answer.name == name);

  /// The code [name] with its values, from wherever the server put it.
  List<Object?>? code(String name) =>
      [ImapAnswer.codeIn(text), for (final answer in answers) answer.code]
          .where((code) => imapText(code.firstOrNull)?.toUpperCase() == name)
          .firstOrNull;
}

/// Commands and answers of IMAP4rev1 (RFC 3501) on one connection.
final class ImapConnection {
  ImapConnection._(this._socket);

  static const int _maxLine = 4 * 1024 * 1024;
  static const int _maxAnswers = 50000;

  /// The answers to one command together, without a text that was asked for.
  static const int _maxReply = 32 * 1024 * 1024;

  final MailSocket _socket;
  int _tag = 0;
  String? _farewell;
  Set<String>? _abilities;

  /// Connects, encrypts and reads the greeting.
  static Future<ImapConnection> open(
    MailServer server, {
    required MailNetwork network,
    required CancelToken cancel,
  }) async {
    final socket = await network.open(server, cancel);
    final connection = ImapConnection._(socket);
    try {
      await connection._greet(server);
      return connection;
    } on Object {
      socket.destroy();
      rethrow;
    }
  }

  Future<void> _greet(MailServer server) async {
    final greeting = _answerOf(await _readPieces(64 * 1024));
    if (greeting.name == 'BYE') {
      throw MailFailure(MailProblem.tryLater, says: greeting.text);
    }
    // Being signed in already, before the encryption, is a trap.
    if (greeting.name != 'OK') throw MailFailure(MailProblem.notUnderstood);
    if (server.startsPlain) {
      final reply = await run(['STARTTLS']);
      if (!reply.isOk) throw MailFailure(MailProblem.noEncryption);
      await _socket.encrypt();
    } else {
      _noteAbilities(greeting.code);
    }
  }

  /// What the server can do, in capitals.
  Future<Set<String>> abilities() async {
    if (_abilities case final known?) return known;
    final reply = await run(['CAPABILITY']);
    if (_abilities == null) throw failureOf(reply);
    return _abilities!;
  }

  /// Asks again: signing in changes the list.
  void forgetAbilities() => _abilities = null;

  void _noteAbilities(List<Object?> code) {
    if (imapText(code.firstOrNull)?.toUpperCase() != 'CAPABILITY') return;
    _abilities = {
      for (final value in code.skip(1)) ?imapText(value)?.toUpperCase(),
    };
  }

  /// Runs one command. A [String] in [parts] is written as it is, and bytes as
  /// a literal; the parts are separated by spaces.
  ///
  /// With [changes] a connection that ends before the answer leaves behind a
  /// failure that [MailFailure.isUnknown].
  Future<ImapReply> run(
    List<Object> parts, {
    int maxLiteral = 1024 * 1024,
    bool changes = false,
    Future<String> Function(String challenge)? answer,
  }) async {
    final tag = 'a${++_tag}';
    final answers = <ImapAnswer>[];
    var line = StringBuffer(tag);
    var isSent = false;
    try {
      for (final part in parts) {
        if (part is List<int>) {
          await _writeLine('$line {${part.length}}');
          final early = await _untilReady(tag, answers, maxLiteral);
          if (early != null) return early;
          await _socket.write(part);
          line = StringBuffer();
        } else {
          line.write(' $part');
        }
      }
      isSent = true;
      await _writeLine('$line');
      while (true) {
        final end = await _next(tag, answers, maxLiteral);
        if (end is ImapReply) return end;
        if (end is String) {
          // An empty line ends a dialog nobody expected.
          await _writeLine(answer == null ? '*' : await answer(end));
        }
      }
    } on MailFailure catch (failure) {
      if (failure.problem != MailProblem.noAnswer) rethrow;
      final farewell = _farewell;
      final failed = farewell == null
          ? failure
          : MailFailure(MailProblem.tryLater, says: farewell);
      throw changes && isSent ? failed.asUnknown() : failed;
    }
  }

  Future<void> _writeLine(String line) =>
      _socket.write(utf8.encode('$line\r\n'));

  /// Waits until the server wants a literal. Returns the end of the command
  /// when it does not want one.
  Future<ImapReply?> _untilReady(
    String tag,
    List<ImapAnswer> answers,
    int maxLiteral,
  ) async {
    while (true) {
      final next = await _next(tag, answers, maxLiteral);
      if (next is ImapReply) return next;
      if (next is String) return null;
    }
  }

  /// Reads one answer: an [ImapReply] when it ends the command [tag], a
  /// [String] when the server waits for more, and null when it was added to
  /// [answers].
  Future<Object?> _next(
    String tag,
    List<ImapAnswer> answers,
    int maxLiteral,
  ) async {
    final pieces = await _readPieces(maxLiteral);
    final first = pieces.first;
    if (first.isNotEmpty && first.first == 0x2b) {
      return readableBytes(first.sublist(1)).trim();
    }
    if (first.isEmpty) return null;
    final values = ImapValues(pieces);
    final mark = values.word();
    if (mark == tag) {
      final status = values.word()?.toUpperCase() ?? '';
      final text = values.restText();
      _noteAbilities(ImapAnswer.codeIn(text));
      return ImapReply(status, text, answers);
    }
    if (mark != '*') throw MailFailure(MailProblem.notUnderstood);
    final answer = _answerOf(pieces);
    if (answer.name == 'BYE') _farewell = answer.text;
    if (answer.name == 'CAPABILITY') {
      _noteAbilities(['CAPABILITY', ...answer.values]);
    }
    _noteAbilities(answer.code);
    answers.add(answer);
    if (answers.length > _maxAnswers) {
      throw MailFailure(MailProblem.notUnderstood);
    }
    return null;
  }

  static ImapAnswer _answerOf(ImapLine pieces) {
    final values = ImapValues(pieces);
    if (values.word() != '*') throw MailFailure(MailProblem.notUnderstood);
    var name = values.word() ?? '';
    final number = int.tryParse(name);
    if (number != null) name = values.word() ?? '';
    name = name.toUpperCase();
    if (const {'OK', 'NO', 'BAD', 'BYE', 'PREAUTH'}.contains(name)) {
      return ImapAnswer(name, text: values.restText());
    }
    return ImapAnswer(name, number: number, values: values.rest());
  }

  static final RegExp _announced = RegExp(r'\{(\d{1,12})\+?\}$');

  /// A line, and the literals announced at its end with what follows them.
  Future<ImapLine> _readPieces(int maxLiteral) async {
    final pieces = <Uint8List>[];
    var total = 0;
    while (true) {
      final line = await _socket.readLine(maxBytes: _maxLine);
      pieces.add(line);
      final tail = latin1.decode(
        Uint8List.sublistView(line, line.length > 20 ? line.length - 20 : 0),
      );
      final count = int.tryParse(_announced.firstMatch(tail)?[1] ?? '');
      if (count == null) return pieces;
      total += line.length + count;
      if (count > maxLiteral || total > _maxReply + maxLiteral) {
        // What follows cannot be skipped without reading all of it.
        _socket.destroy();
        throw MailFailure(MailProblem.tooLarge);
      }
      pieces.add(await _socket.readBytes(count));
    }
  }

  /// Says goodbye without waiting for long, and closes the connection.
  Future<void> close() async {
    try {
      await _writeLine('a${++_tag} LOGOUT');
    } on MailFailure {
      // It is closed already.
    }
    _socket.destroy();
  }

  void destroy() => _socket.destroy();
}

/// Why the server refused, from its code or its words.
MailFailure failureOf(ImapReply reply) {
  final code = imapText(ImapAnswer.codeIn(reply.text).firstOrNull);
  final problem = switch (code?.toUpperCase()) {
    'NONEXISTENT' || 'TRYCREATE' => MailProblem.notFound,
    'LIMIT' || 'UNAVAILABLE' || 'INUSE' || 'SERVERBUG' => MailProblem.tryLater,
    'TOOBIG' => MailProblem.tooLarge,
    _ => MailProblem.refused,
  };
  return MailFailure(problem, says: reply.text);
}
