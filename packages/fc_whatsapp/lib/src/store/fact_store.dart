import 'dart:typed_data';

import 'whatsapp_db.dart';

/// Single values with a name.
final class FactStore {
  FactStore(this._db);

  final WhatsAppDb _db;

  Uint8List? read(String name) {
    final row = _db.selectOne('SELECT sealed FROM facts WHERE name = ?', [
      name,
    ]);
    if (row == null) return null;
    return _db.unseal('facts', name, row['sealed'] as Uint8List);
  }

  /// Null forgets the value.
  void write(String name, List<int>? value) {
    if (value == null) {
      _db.run('DELETE FROM facts WHERE name = ?', [name]);
    } else {
      _db.run('INSERT OR REPLACE INTO facts(name, sealed) VALUES (?, ?)', [
        name,
        _db.seal('facts', name, value),
      ]);
    }
  }

  int? readNumber(String name) {
    final bytes = read(name);
    return bytes == null
        ? null
        : ByteData.sublistView(bytes).getInt64(0, Endian.little);
  }

  void writeNumber(String name, int? value) => write(
    name,
    value == null
        ? null
        : (ByteData(8)..setInt64(0, value, Endian.little)).buffer.asUint8List(),
  );
}
