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

/// What people write to make somebody stop, by the language of the app, each
/// word as it is understood when it stands alone. None of them also says no:
/// that only refuses what was asked.
const Map<String, Set<String>> stopWords = {
  'ar': {'توقف', 'توقفي', 'قف'},
  'cs': {'stop', 'zastav', 'přestaň'},
  'de': {'stop', 'stopp', 'halt', 'anhalten', 'aufhören'},
  'en': {'stop'},
  'es': {'para', 'detente', 'alto'},
  'fr': {'stop', 'arrête', 'arrete', 'arrêtez'},
  'hi': {'रुको', 'रुकिए', 'रुक जाओ', 'ruko'},
  'id': {'berhenti', 'hentikan', 'setop'},
  'it': {'stop', 'fermati', 'ferma'},
  'ja': {'止まって', '止めて', 'やめて', 'ストップ', '停止'},
  'ko': {'멈춰', '멈춰요', '그만', '중지', '스톱'},
  'nl': {'stop', 'stoppen'},
  'pl': {'stop', 'przestań', 'zatrzymaj', 'zatrzymaj się'},
  'pt': {'pare', 'para', 'parar'},
  'ru': {'стоп', 'остановись', 'остановитесь', 'хватит'},
  'th': {'หยุด', 'หยุดก่อน'},
  'tr': {'dur', 'durdur'},
  'uk': {'стоп', 'зупинись', 'зупиніться', 'досить'},
  'vi': {'dừng', 'dừng lại', 'ngừng'},
  'zh': {'停', '停止', '停下', '停下来', '停下來'},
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
  final word = _wordIn(text);
  final own = _plainLanguage(language);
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

/// Reads [emoji] as a yes, a no, or as null, which is neither.
bool? readThumb(String emoji) {
  final sign = _wordIn(emoji);
  return _thumbs.yes.contains(sign)
      ? true
      : _thumbs.no.contains(sign)
      ? false
      : null;
}

/// Whether [text] only tells the agent to stop, in the [language] of the app or
/// in English.
bool isPlainStop(String text, {required String language}) {
  final word = _wordIn(text);
  return stopWords['en']!.contains(word) ||
      (stopWords[_plainLanguage(language)]?.contains(word) ?? false);
}

String _wordIn(String text) => text
    .trim()
    .replaceAll(_shades, '')
    .replaceFirst(_ending, '')
    .replaceAll(_spaces, ' ')
    .replaceAll('’', "'")
    // Turkish keyboards begin a line with it.
    .replaceAll('İ', 'i')
    .toLowerCase();

String _plainLanguage(String language) => language.split(RegExp('[-_]')).first;
