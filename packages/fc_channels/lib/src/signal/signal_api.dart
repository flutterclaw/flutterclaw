import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/service_client.dart';

/// The server and number a Signal channel is set up with.
final class SignalApi {
  /// [login] is `user:password` for a proxy in front of the server.
  SignalApi({
    required this._http,
    required this._address,
    required this._number,
    String login = '',
  }) : headers = login.isEmpty
           ? const {}
           : {'authorization': 'Basic ${base64.encode(utf8.encode(login))}'};

  static const _noAccount = ChannelProblem.needsOwner(
    'signal-cli-rest-api has no account for this number. Register or link '
    'the number there.',
    fault: ChannelFault.accountMissing,
  );

  final ServiceClient _http;
  final String _address;
  final String _number;

  /// What every request and the WebSocket carry.
  final Map<String, String> headers;

  /// The number as Signal writes it: `+` and digits.
  String get number => _number.replaceAll(RegExp(r'[\s().-]'), '');

  /// Throws a [ChannelProblem] when the settings cannot work.
  void check() {
    final url = Uri.tryParse(_address);
    if (url == null ||
        !(url.isScheme('http') || url.isScheme('https')) ||
        url.host.isEmpty) {
      throw const ChannelProblem.needsOwner(
        'Enter the address of signal-cli-rest-api, such as '
        'http://192.168.1.10:8080.',
        fault: ChannelFault.malformed,
        details: ['url'],
      );
    }
    // The address is stored with the settings, which are no place for it.
    if (url.userInfo.isNotEmpty) {
      throw const ChannelProblem.needsOwner(
        'Put the user and password under "Proxy sign-in", not in the address.',
        fault: ChannelFault.malformed,
        details: ['url'],
      );
    }
    if (!RegExp(r'^\+[0-9]{6,15}$').hasMatch(number)) {
      throw const ChannelProblem.needsOwner(
        'Enter the Signal number with its country code, such as '
        '+34600000000.',
        fault: ChannelFault.malformed,
        details: ['number'],
      );
    }
  }

  Uri url(List<String> segments, {Map<String, String>? query}) {
    final base = Uri.parse(_address);
    return base.replace(
      pathSegments: [
        ...base.pathSegments.where((segment) => segment.isNotEmpty),
        ...segments,
      ],
      queryParameters: query,
    );
  }

  /// Throws [ServiceUnreachable] or [CancelledException].
  Future<ServiceReply> request(
    String method,
    List<String> segments, {
    Map<String, String>? query,
    Object? json,
    Duration timeout = const Duration(seconds: 20),
    required CancelToken cancel,
  }) => _http.send(
    method,
    url(segments, query: query),
    headers: headers,
    json: json,
    timeout: timeout,
    cancel: cancel,
  );

  /// The decoded body of a successful GET; otherwise throws a
  /// [ChannelProblem].
  Future<Object?> get(
    List<String> segments, {
    Map<String, String>? query,
    Duration timeout = const Duration(seconds: 20),
    required CancelToken cancel,
  }) async {
    final ServiceReply reply;
    try {
      reply = await request(
        'GET',
        segments,
        query: query,
        timeout: timeout,
        cancel: cancel,
      );
    } on ServiceUnreachable catch (error) {
      throw ChannelProblem.passing(
        'signal-cli-rest-api is not reachable: ${error.reason}',
        fault: ChannelFault.unreachable,
      );
    }
    if (!reply.isOk) throw problemOf(reply.status, outputOf(reply));
    try {
      return jsonDecode(reply.text);
    } on FormatException {
      throw const ChannelProblem.passing(
        'The server did not answer like signal-cli-rest-api.',
      );
    }
  }

  Stream<List<int>> attachment(String id, {required CancelToken cancel}) =>
      _http.download(
        url(['v1', 'attachments', id]),
        headers: headers,
        cancel: cancel,
      );

  /// Everything the server said about what went wrong: often the whole output
  /// of signal-cli, which begins with its log and ends with the error.
  static String outputOf(ServiceReply reply) =>
      reply.json.text('error') ?? 'status ${reply.status}';

  /// The last line of [output], in a length to show.
  static String errorOf(String output) {
    final line = output
        .trim()
        .split('\n')
        .last
        .trim()
        .replaceAll(RegExp(r'\s+'), ' ');
    return redactSecrets(
      line.length > 200 ? '${line.substring(0, 200)}…' : line,
    );
  }

  /// [output] as [outputOf] returns it.
  static ChannelProblem problemOf(int status, String output) {
    final said = output.toLowerCase();
    if (status == 401 || status == 403) {
      return const ChannelProblem.needsOwner(
        'The server refused the request. Check the proxy sign-in.',
        fault: ChannelFault.signInRefused,
      );
    }
    if (status == 404) {
      return const ChannelProblem.needsOwner(
        'There is no signal-cli-rest-api at this address.',
        fault: ChannelFault.addressWrong,
      );
    }
    if (said.contains('not registered') ||
        said.contains('no such account') ||
        said.contains('specified account does not exist')) {
      return _noAccount;
    }
    return ChannelProblem.passing(
      'signal-cli-rest-api answered: ${errorOf(output)}',
    );
  }

  /// Asks which mode the server runs in and whether it has the account.
  /// Returns true for the json-rpc modes.
  Future<bool> probe(CancelToken cancel) async {
    check();
    final about = asJsonMap(await get(['v1', 'about'], cancel: cancel));
    final mode = about?.str('mode');
    if (mode == null) {
      throw const ChannelProblem.needsOwner(
        'There is no signal-cli-rest-api at this address.',
        fault: ChannelFault.addressWrong,
      );
    }
    final accounts = await get(['v1', 'accounts'], cancel: cancel);
    // Versions up to 0.100 list numbers, later ones objects.
    if (accounts is List<Object?> &&
        !accounts.any((it) => (asJsonMap(it)?['number'] ?? it) == number)) {
      throw _noAccount;
    }
    return mode.startsWith('json-rpc');
  }
}
