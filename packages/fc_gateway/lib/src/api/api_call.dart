import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../auth/client_record.dart';
import '../server/request.dart';
import 'api_error.dart';

/// Largest request body, as in Hermes: room for inline images.
const int maxApiBodyBytes = 10000000;

/// One authenticated request to the API server.
final class ApiCall {
  ApiCall(
    this.request, {
    required this.agent,
    this.caller,
    this.args = const {},
  });

  final GatewayRequest request;

  /// Null on the public routes, which ask for no key.
  final Caller? caller;

  /// The agent the `/p/<profile>` prefix chose, else the default one.
  final AgentProfile agent;

  /// Values of the `{name}` parts of the route.
  final Map<String, String> args;

  Principal get by =>
      caller?.principal ??
      const Principal(id: 'anonymous', surface: Surface.peer);

  /// Another agent, which sees only what it started and never approves.
  bool get isPeer => by.surface == Surface.peer;

  /// How long the body was that [body] has read.
  int get bodyBytes => _bodyBytes;
  int _bodyBytes = 0;

  String arg(String name) => args[name] ?? '';

  /// The body as a JSON object.
  Future<JsonMap> body({
    String invalidJson = 'Invalid JSON in request body',
    bool isOptional = false,
  }) async {
    final List<int> bytes;
    try {
      bytes = await request.readBody(limit: maxApiBodyBytes);
    } on BodyTooLarge {
      throw ApiError.tooLarge;
    }
    _bodyBytes = bytes.length;
    if (isOptional && bytes.isEmpty) return const {};
    final Object? value;
    try {
      value = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      throw ApiError(400, invalidJson);
    }
    return asJsonMap(value) ??
        (throw const ApiError(400, 'Request body must be a JSON object'));
  }
}

/// Reads a boolean the way Hermes does: `true`, `1`, `"true"`, `"yes"`, `"on"`.
bool coerceBool(Object? value, {bool otherwise = false}) => switch (value) {
  final bool flag => flag,
  final num number => number != 0,
  final String text => const {
    '1',
    'true',
    'yes',
    'on',
  }.contains(text.trim().toLowerCase()),
  _ => otherwise,
};

/// A time as Hermes sends it: unix seconds with a fraction.
double? unixSeconds(DateTime? time) =>
    time == null ? null : time.millisecondsSinceEpoch / 1000;
