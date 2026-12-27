import 'package:fc_client/fc_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/state/joined_drafts.dart';

LocalFile _file(String id) => LocalFile(
  id: id,
  name: id,
  mimeType: 'text/plain',
  path: '/$id',
  size: 1,
  read: (_) => const Stream.empty(),
);

void main() {
  test('texts stand below each other, and a file is there once', () {
    final written = ChatMessage(text: 'Written', files: [_file('a')]);
    final said = ChatMessage(text: 'Said', files: [_file('a'), _file('b')]);
    final both = written.followedBy(said);
    expect(both.text, 'Written\n\nSaid');
    expect(both.files.map((file) => file.id), ['a', 'b']);
    const nothing = ChatMessage(text: ' ');
    expect(nothing.followedBy(said).text, 'Said');
    expect(written.followedBy(nothing).text, 'Written');
  });
}
