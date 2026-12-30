/// Primitives shared by every FlutterClaw package.
///
/// Nothing here knows about agents, providers or protocols, and nothing here
/// imports Flutter, so the same code runs on the UI isolate, on the runtime
/// isolate, in tests and in the headless gateway.
library;

export 'src/async/coalescer.dart';
export 'src/async/mutex.dart';
export 'src/async/ring_buffer.dart';
export 'src/cancel.dart';
export 'src/clock.dart';
export 'src/http/http_call.dart';
export 'src/http/sse.dart';
export 'src/ids.dart';
export 'src/json.dart';
export 'src/redact.dart';
export 'src/retry/backoff.dart';
export 'src/text/address_text.dart';
export 'src/text/local_formats.dart';
export 'src/text/phone_numbers.dart';
export 'src/text/phrases.dart';
export 'src/text/revealed.dart';
export 'src/text/sentences.dart';
export 'src/text/whole_characters.dart';
export 'src/wire/isolate_link.dart';
export 'src/wire/json_lane.dart';
export 'src/wire/json_rpc.dart';
export 'src/wire/keep_alive.dart';
export 'src/wire/message_meter.dart';
export 'src/wire/message_socket.dart';
export 'src/wire/open_socket.dart';
export 'src/wire/socket_wrapper.dart';
