import '../connection/stanzas.dart';
import '../people/wa_line.dart';
import 'envelope.dart';

/// What the owner calls themselves, which other people see next to messages.
///
/// Only their phone knows it. This device learns it from what they write there,
/// and has to tell the server.
final class OwnerName {
  OwnerName(this._line) : _name = _line.link.name;

  final WaLine _line;
  String? _name;

  /// Call it for each message that could be read.
  void learnFrom(Envelope envelope) {
    final Envelope(:name, :isOurs) = envelope;
    if (!isOurs || name == null || name == _name) return;
    _name = name;
    _line.db.link.update((link) => link.copyWith(name: name));
    if (_line.connection.isOpen) _line.connection.send(presenceOf(name));
  }
}
