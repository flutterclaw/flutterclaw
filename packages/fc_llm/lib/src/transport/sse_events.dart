import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../http/llm_http.dart';
import '../model/error.dart';
import 'transport.dart';

/// Reads a `text/event-stream` body. Servers that ignore `stream: true` answer
/// with one JSON document, which is passed on as a single event.
Stream<WireEvent> sseEvents(WireResponse response) async* {
  final type = response.contentType;
  if (type == 'application/json') {
    yield (
      name: null,
      // The router's limit for silence is shorter for nearly every model.
      data: await response.readText(
        maxBytes: 16 * 1024 * 1024,
        limit: const Duration(minutes: 10),
      ),
    );
    return;
  }
  if (type == 'text/html') {
    await response.readText(maxBytes: 1);
    // Typical of the login page of a public Wi-Fi network.
    throw const LlmException(
      LlmFailure.network,
      'A web page came back instead of an answer. '
      'The network may want you to sign in.',
    );
  }
  await for (final event in decodeSse(response.body)) {
    yield (name: event.event, data: event.data);
  }
}

/// Decodes the data of an event. Throws an [LlmException] for anything but a
/// JSON object, because a damaged event means that content was lost.
JsonMap eventJson(WireEvent event) {
  try {
    final json = asJsonMap(jsonDecode(event.data));
    if (json != null) return json;
  } on FormatException {
    // Reported below like any other unexpected value.
  }
  // Most often the last event of a connection that broke off.
  throw const LlmException(
    LlmFailure.incompleteResponse,
    'The provider sent an event that could not be read.',
  );
}
