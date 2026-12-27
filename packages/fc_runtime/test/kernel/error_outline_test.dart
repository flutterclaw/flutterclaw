import 'package:fc_core/fc_core.dart' show errorOutline;
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  test('a row that could not be written is not repeated in the log', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    db.execute('CREATE TABLE messages (text TEXT CHECK (length(text) < 3))');
    late final SqliteException error;
    try {
      db.execute('INSERT INTO messages VALUES (?)', ['Meet me at the lake']);
    } on SqliteException catch (caught) {
      error = caught;
    }
    expect('$error', contains('lake'));
    expect(errorOutline(error), contains('CHECK constraint failed'));
    expect(errorOutline(error), isNot(contains('lake')));
  });
}
