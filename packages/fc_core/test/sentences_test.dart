import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

void main() {
  test('two sentences have a space between them only where it is written', () {
    expect(
      joinSentences(['No space left.', 'Delete some.']),
      'No space left. Delete some.',
    );
    expect(joinSentences(['也无法回答。', '请删除一些。']), '也无法回答。请删除一些。');
    expect(joinSentences(['応答できません。', '削除してください。']), '応答できません。削除してください。');
    expect(joinSentences(['', 'Nur einer.', '']), 'Nur einer.');
    expect(joinSentences(const []), isEmpty);
  });
}
