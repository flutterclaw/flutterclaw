import 'dart:async';
import 'dart:convert';

/// One server-sent event.
typedef SseEvent = ({String? id, String? event, String data});

/// Decodes a `text/event-stream` body.
///
/// Bytes are decoded as UTF-8 across chunk boundaries, CR, LF and CRLF line
/// ends are accepted, comments are skipped, and a last event without a final
/// blank line is still delivered, because several providers omit it.
///
/// [onRetry] hears how long the server wants a client to wait before it
/// connects again. That may come without an event.
Stream<SseEvent> decodeSse(
  Stream<List<int>> body, {
  void Function(Duration wait)? onRetry,
}) async* {
  String? id;
  String? event;
  final data = StringBuffer();
  var hasData = false;
  await for (final line in const Utf8Decoder(
    allowMalformed: true,
  ).bind(body).transform(const LineSplitter())) {
    if (line.isEmpty) {
      if (hasData) yield (id: id, event: event, data: data.toString());
      event = null;
      data.clear();
      hasData = false;
      continue;
    }
    if (line.startsWith(':')) continue;
    final colon = line.indexOf(':');
    final field = colon < 0 ? line : line.substring(0, colon);
    var value = colon < 0 ? '' : line.substring(colon + 1);
    if (value.startsWith(' ')) value = value.substring(1);
    switch (field) {
      case 'data':
        if (hasData) data.write('\n');
        data.write(value);
        hasData = true;
      case 'event':
        event = value;
      case 'id':
        id = value;
      case 'retry':
        // Whatever is no number, or a senseless one, is to be ignored.
        if (RegExp(r'^[0-9]{1,12}$').hasMatch(value)) {
          onRetry?.call(Duration(milliseconds: int.parse(value)));
        }
    }
  }
  if (hasData) yield (id: id, event: event, data: data.toString());
}

/// Encodes one server-sent event. [data] must be a single line, which JSON
/// text always is.
String encodeSse(String data, {String? event, String? id}) {
  assert(!data.contains('\n'), 'SSE data must be one line');
  final out = StringBuffer();
  if (id != null) out.write('id: $id\n');
  if (event != null) out.write('event: $event\n');
  out.write('data: $data\n\n');
  return out.toString();
}
