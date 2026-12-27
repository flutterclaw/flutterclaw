import 'package:fc_core/fc_core.dart';

import '../json_fields.dart';
import '../server_info.dart';
import '../values/error_surface.dart';
import '../values/prompt_card.dart';
import '../values/session.dart';
import '../values/session_info.dart';
import '../values/usage.dart';

part 'decoder.dart';
part 'local_events.dart';
part 'machine_events.dart';
part 'prompt_events.dart';
part 'session_events.dart';
part 'side_events.dart';
part 'tool_events.dart';
part 'turn_events.dart';

/// Something that happened on the server.
///
/// The set is closed, so a `switch` over it is checked by the compiler.
/// Whatever this version does not know arrives as [UnknownEvent].
sealed class HermesEvent {
  const HermesEvent();

  /// Decodes the payload of an event named [type]. Never throws: an unknown
  /// name and a payload without its required fields give an [UnknownEvent].
  factory HermesEvent.decode(
    String type,
    JsonMap payload, {
    String sessionId = '',
  }) {
    final decoder = _decoders[type];
    if (decoder == null) return UnknownEvent(type, payload);
    try {
      return decoder(payload, sessionId);
    } on JsonShapeError {
      return UnknownEvent(type, payload);
    }
  }

  /// The event names this version understands.
  static Set<String> get knownTypes => _decoders.keys.toSet();
}

/// An event of a newer server, or one whose payload was not usable.
final class UnknownEvent extends HermesEvent {
  const UnknownEvent(this.type, this.payload);

  final String type;
  final JsonMap payload;
}
