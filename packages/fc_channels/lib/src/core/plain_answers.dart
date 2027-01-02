/// What people write for yes and for no when nobody gives them buttons, by the
/// language of the app. Only words that say nothing else when they stand alone:
/// one that also greets, thanks or asks is missing on purpose. Without an accent
/// where phones are often used without it.
const Map<String, ({Set<String> yes, Set<String> no})> plainWords = {
  'ar': (
    yes: {'نعم', 'أجل', 'موافق', 'أوافق', 'اوافق', 'حسنا', 'حسنًا'},
    no: {'لا', 'كلا', 'أرفض', 'ارفض', 'إلغاء', 'الغاء'},
  ),
  'cs': (
    yes: {'ano', 'jo', 'jasně', 'souhlasím', 'povolit'},
    no: {'ne', 'nepovolit', 'zamítnout', 'zrušit'},
  ),
  'de': (
    yes: {'ja', 'jawohl', 'jep', 'in ordnung', 'einverstanden', 'erlauben'},
    no: {'nein', 'nee', 'nö', 'nicht erlauben', 'ablehnen', 'abbrechen'},
  ),
  'en': (
    yes: {
      'yes', 'yep', 'yeah', 'yes please', 'ok', 'okay', 'sure', //
      'allow', 'approve',
    },
    no: {
      'no', 'nope', 'no thanks', 'deny', 'cancel', //
      "don't", "don't allow", 'do not allow',
    },
  ),
  'es': (
    yes: {'sí', 'si', 'vale', 'de acuerdo', 'permitir', 'aprobar'},
    no: {'no', 'no permitir', 'denegar', 'rechazar', 'cancelar'},
  ),
  'fr': (
    yes: {'oui', 'ouais', "d'accord", 'autoriser', 'accepter'},
    no: {'non', 'ne pas autoriser', 'refuser', 'annuler'},
  ),
  'hi': (
    yes: {'हाँ', 'हां', 'जी हाँ', 'जी हां', 'ठीक है', 'haan', 'han'},
    no: {'नहीं', 'जी नहीं', 'मत करो', 'nahi', 'nahin'},
  ),
  'id': (
    yes: {'ya', 'iya', 'oke', 'boleh', 'setuju', 'izinkan'},
    no: {'tidak', 'nggak', 'enggak', 'jangan', 'tolak', 'batal'},
  ),
  'it': (
    yes: {'sì', 'si', "si'", 'va bene', "d'accordo", 'consenti'},
    no: {'no', 'non consentire', 'rifiuta', 'annulla'},
  ),
  'ja': (
    yes: {'はい', 'うん', 'いいよ', 'オーケー', '許可', '許可する'},
    no: {'いいえ', 'いや', 'だめ', 'ダメ', '許可しない', '拒否', 'キャンセル'},
  ),
  'ko': (
    yes: {'네', '예', '응', '그래', '좋아', '좋아요', '허용', '오케이'},
    no: {'아니요', '아니오', '아니', '안 돼', '안돼', '허용 안 함', '거부', '취소'},
  ),
  'nl': (
    yes: {'ja', 'jep', 'oké', 'oke', 'akkoord', 'toestaan'},
    no: {'nee', 'neen', 'niet toestaan', 'weigeren', 'annuleren'},
  ),
  'pl': (
    yes: {'tak', 'zgoda', 'zgadzam się', 'dobrze', 'okej', 'zezwól'},
    no: {'nie', 'nie zezwalaj', 'odmów', 'anuluj'},
  ),
  'pt': (
    yes: {'sim', 'pode', 'está bem', 'de acordo', 'permitir', 'aprovar'},
    no: {'não', 'nao', 'não permitir', 'negar', 'recusar', 'cancelar'},
  ),
  'ru': (
    yes: {'да', 'ок', 'окей', 'хорошо', 'согласен', 'согласна', 'разрешить'},
    no: {'нет', 'не надо', 'нельзя', 'не разрешать', 'запретить', 'отмена'},
  ),
  'th': (
    yes: {'ใช่', 'ได้', 'ได้เลย', 'ตกลง', 'โอเค', 'อนุญาต'},
    no: {'ไม่', 'ไม่ใช่', 'ไม่ได้', 'ไม่อนุญาต', 'ยกเลิก'},
  ),
  'tr': (
    yes: {'evet', 'tamam', 'olur', 'izin ver', 'onayla'},
    no: {'hayır', 'hayir', 'olmaz', 'izin verme', 'reddet', 'iptal'},
  ),
  'uk': (
    yes: {'так', 'ок', 'окей', 'добре', 'гаразд', 'дозволити'},
    no: {'ні', 'не треба', 'не можна', 'не дозволяти', 'скасувати'},
  ),
  'vi': (
    yes: {'có', 'vâng', 'ừ', 'đồng ý', 'được', 'cho phép'},
    no: {'không', 'khong', 'đừng', 'không cho phép', 'từ chối', 'hủy', 'huỷ'},
  ),
  'zh': (
    yes: {'是', '是的', '好', '好的', '可以', '行', '同意', '允许', '允許'},
    no: {'不', '不是', '不行', '不可以', '不要', '否', '不允许', '不允許', '拒绝', '拒絕', '取消'},
  ),
};

/// Only in English: a lone "y" is "and" in Spanish.
const ({Set<String> yes, Set<String> no}) _letters = (yes: {'y'}, no: {'n'});

const ({Set<String> yes, Set<String> no}) _thumbs = (yes: {'👍'}, no: {'👎'});

/// Skin tones, and the sign that asks for a picture.
final RegExp _shades = RegExp(r'[\u{1F3FB}-\u{1F3FF}\uFE0F]', unicode: true);

/// A question mark stays: "Yes?" is a question and no answer.
final RegExp _ending = RegExp(r'[\s.!,。！，।]+$');
final RegExp _spaces = RegExp(r'\s+');

/// Reads [text] as a yes, true, or a no, false. Null when it is anything else:
/// the whole text has to be one word of the list, in the [language] of the app,
/// such as `pt` or `zh-Hant`, or in English.
bool? readPlainAnswer(String text, {required String language}) {
  final word = text
      .trim()
      .replaceAll(_shades, '')
      .replaceFirst(_ending, '')
      .replaceAll(_spaces, ' ')
      .replaceAll('’', "'")
      // Turkish keyboards begin a line with it.
      .replaceAll('İ', 'i')
      .toLowerCase();
  final own = language.split(RegExp('[-_]')).first;
  final lists = [
    plainWords['en']!,
    ?plainWords[own],
    _thumbs,
    if (own == 'en') _letters,
  ];
  if (lists.any((list) => list.yes.contains(word))) return true;
  if (lists.any((list) => list.no.contains(word))) return false;
  return null;
}
