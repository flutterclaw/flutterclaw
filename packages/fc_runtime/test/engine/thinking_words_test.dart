import 'package:fc_runtime/src/engine/thinking/thinking_words.dart';
import 'package:test/test.dart';

/// By language, as somebody would write them.
const Map<String, List<String>> _harder = {
  'en': [
    'Think harder.',
    'think hard about how to split the bill',
    'Please think more about this.',
    'Can you think deeply before you answer?',
    'Fix the bug. Think carefully!',
    'and think a bit harder, please',
  ],
  'de': ['Denk bitte genau nach.', 'Überleg gut, bevor du antwortest'],
  'fr': ['Réfléchis bien.', 'S’il te plaît, réfléchis davantage à ça'],
  'es': ['Piensa más.', 'Por favor, piensa bien en esto'],
  'pt': ['Pense bem antes de responder.'],
  'it': ['Pensaci bene.', 'ragiona a fondo'],
  'nl': ['Denk goed na.', 'Denk er eens goed over na'],
  'pl': ['Pomyśl dłużej.', 'Zastanów się dobrze'],
  'cs': ['Dobře se zamysli.', 'Přemýšlej víc'],
  'ru': ['Подумай хорошенько.', 'А теперь подумайте ещё лучше'],
  'uk': ['Подумай добре.'],
  'id': ['Pikirkan baik-baik.'],
  'vi': ['Hãy suy nghĩ kỹ.', 'Nghĩ kỹ hơn đi'],
  'ar': ['فكّر جيداً', 'من فضلك فكر أكثر'],
  'tr': ['Bunu iyice düşün.', 'Daha fazla düşün lütfen'],
  'ja': ['よく考えてください。', 'この問題はじっくり考えて'],
  'ko': ['잘 생각해 줘', '더 깊이 생각해 보세요.'],
  'hi': ['ध्यान से सोचो।', 'अच्छे से सोचकर बताओ'],
  'th': ['คิดให้รอบคอบก่อนตอบ', 'ลองคิดให้ดีๆ หน่อย'],
  'zh': ['请仔细想想。', '认真思考一下这个问题', '再好好想想', '深度思考'],
};

const Map<String, List<String>> _none = {
  'en': ["Don't think, just answer.", 'no thinking', 'Do not think too much!'],
  'de': ['Denk nicht lange nach.'],
  'fr': ['Ne réfléchis pas trop.', 'Réponds sans réfléchir'],
  'es': ['No pienses mucho, dime un número'],
  'pt': ['Não pense muito.'],
  'it': ['Rispondi senza pensare.'],
  'nl': ['Denk niet na.'],
  'pl': ['Nie zastanawiaj się.'],
  'cs': ['Nepřemýšlej.'],
  'ru': ['Не думай, отвечай.'],
  'uk': ['Не думай довго.'],
  'id': ['Tidak perlu berpikir, jawab saja'],
  'vi': ['Không cần suy nghĩ.'],
  'ar': ['لا تفكر'],
  'tr': ['Fazla düşünme.'],
  'ja': ['考えなくていいよ。', '深く考えないで答えて'],
  'ko': ['생각하지 마', '생각하지 말고 바로 말해'],
  'hi': ['मत सोचो।'],
  'th': ['ไม่ต้องคิด ตอบเลย'],
  'zh': ['不用思考，直接回答', '别想了'],
};

/// Sentences that only speak of thinking.
const List<String> _nothing = [
  'What do you think?',
  'I think more people should cycle.',
  'I think harder tasks come first.',
  "I don't think so.",
  "Don't think that I forgot the milk.",
  'She said she would think about it',
  'What does "think harder" mean?',
  '> think harder\nThat is what he wrote to me.',
  'Run `think harder` in the shell',
  'There is no thinking allowed here, said the sign.',
  'Ich denke, das ist gut.',
  'Je réfléchis bien souvent à la mer.',
  'Creo que piensa mucho en ti',
  'Non pensarci, va tutto bene.',
  'Я думаю, что лучше подождать',
  'Bence eleştirel düşünme',
  '考えてみたら、そうですね',
  '잘 생각해 보니 아니야',
  'ไม่ต้องคิดมากนะ',
  '我仔细想想还是算了',
  '不要想太多',
  '你觉得呢？',
  '',
];

void main() {
  test('a request for more thought is heard in every language', () {
    for (final MapEntry(key: language, value: messages) in _harder.entries) {
      for (final message in messages) {
        expect(
          thinkingAsked(message),
          ThinkingAsked.harder,
          reason: '$language: $message',
        );
      }
    }
    expect(_harder, hasLength(20));
  });

  test('so is one for none', () {
    for (final MapEntry(key: language, value: messages) in _none.entries) {
      for (final message in messages) {
        expect(
          thinkingAsked(message),
          ThinkingAsked.none,
          reason: '$language: $message',
        );
      }
    }
    expect(_none, hasLength(20));
  });

  test('ultrathink counts wherever it stands', () {
    for (final message in [
      'ultrathink',
      'Refactor this, and ultrathink about the names.',
      'ULTRA THINK please',
    ]) {
      expect(thinkingAsked(message), ThinkingAsked.hardest, reason: message);
    }
  });

  test('speaking of thinking asks for nothing', () {
    for (final message in _nothing) {
      expect(thinkingAsked(message), isNull, reason: message);
    }
  });
}
