import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../tools/net/safe_http.dart';
import '../tools/pipeline/untrusted.dart';
import '../tools/text_window.dart';
import 'mcp_client.dart';
import 'mcp_event_stream.dart' show mcpMessagesIn;
import 'mcp_protocol.dart';

/// What a server says in the [body] of a refusal, or null when that is nothing
/// a person would want to read, such as the page of a firewall.
String? reasonIn(String body, {required String mimeType}) {
  final json = mcpMessagesIn(body).firstOrNull;
  if (json == null) {
    return mimeType == 'text/plain' ? shownReason(body) : null;
  }
  final error = json['error'];
  final details = [
    asJsonMap(error)?.text('message'),
    json.text('error_description'),
    json.text('message'),
    json.text('detail'),
  ].nonNulls.firstOrNull;
  return shownReason(
    {if (error is String) error.trim(), ?details?.trim()}.join(': '),
  );
}

/// What may be shown of a reason that a server gives, or null when that is
/// nothing.
String? shownReason(String text) {
  final head = redactSecrets(safeHead(text, 4000));
  final shown = oneLine(neutralizeMarkers(head), 300);
  return shown.isEmpty ? null : shown;
}

/// A request that was refused with [status] and nothing of the protocol. Only
/// from 500 on, the server may have done something before.
McpTransportError refusedWith(int status, String? reason) => McpTransportError(
  'The server answered with an error ($status)'
  '${reason == null ? '.' : ': $reason'}',
  status: status,
  wasExecuted: status >= 500,
  quotesServer: reason != null,
);

/// The same for a [response] that was not read yet.
Future<McpTransportError> refusalOf(SafeHttpResponse response) async {
  String? reason;
  try {
    final (:bytes, wasCut: _) = await response.read(
      maxBytes: 64 * 1024,
      timeout: McpClient.quickTimeout,
    );
    reason = reasonIn(
      utf8.decode(bytes, allowMalformed: true),
      mimeType: response.mimeType,
    );
  } on SafeHttpException {
    // The status says enough.
  }
  return refusedWith(response.status, reason);
}

/// What the [error] of a connection means for a request. [wasSent] is given
/// when it is known from elsewhere.
McpTransportError brokenBy(SafeHttpException error, {bool? wasSent}) =>
    McpTransportError(
      error.message,
      wasExecuted: wasSent ?? error.wasSent,
      quotesServer: error.quotesOthers,
    );

/// Whether the [body] of a refusal says that the session of [era] is over, or
/// never was, as after a restart of the server. It has done nothing then.
///
/// The protocol wants a 404 for that, but servers made with its TypeScript SDK
/// answer 400 with one of two sentences. They count only as a whole: the same
/// words in another error are about something else.
bool endsSession(
  String body, {
  required String mimeType,
  required HandshakeEra era,
}) {
  final error = mcpMessagesIn(body).firstOrNull?.object('error');
  if (error?.integer('code') == -32000 &&
      const {
        'bad request: no valid session id provided',
        'bad request: server not initialized',
      }.contains(error!.str('message')?.trim().toLowerCase())) {
    return true;
  }
  return era.sessionId != null &&
      _overSession.hasMatch(reasonIn(body, mimeType: mimeType) ?? '');
}

final RegExp _overSession = RegExp(
  r'^(bad request: |not found: )?session (not found|expired)\b',
  caseSensitive: false,
);
