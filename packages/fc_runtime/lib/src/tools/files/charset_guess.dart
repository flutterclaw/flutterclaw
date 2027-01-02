import 'dart:math';
import 'dart:typed_data';

import 'package:fc_mail/fc_mail.dart' show decodeNamed;

/// What programs in the West wrote before UTF-8, and what text is taken for when
/// nothing speaks for another one.
const String westernCharset = 'Windows-1252';

/// The character set of text that is not UTF-8 and does not say what it is, or
/// null when that is not clear.
///
/// A wrong guess makes good text unreadable, so each one needs a good number of
/// signs that only this set gives, and nothing that speaks against it.
String? guessCharset(Uint8List bytes) {
  final start = bytes.indexWhere((byte) => byte >= 0x80);
  if (start < 0 || isMostlyUtf8(bytes)) return null;
  // Everything before is ASCII, so a character begins here.
  final sample = Uint8List.sublistView(
    bytes,
    start,
    min(bytes.length, start + 65536),
  );
  if (_isJapanese(sample, 'Shift_JIS')) return 'Shift_JIS';
  if (_isJapanese(sample, 'EUC-JP')) return 'EUC-JP';
  if (_isCyrillic(sample)) return 'Windows-1251';
  return _pairsOf(sample);
}

/// Whether most of what is not ASCII in [bytes] is valid UTF-8. Text with one
/// broken character, or cut within one, is still that.
bool isMostlyUtf8(Uint8List bytes) {
  var valid = 0;
  var broken = 0;
  for (var i = 0; i < bytes.length; i++) {
    final byte = bytes[i];
    if (byte < 0x80) continue;
    final more = switch (byte) {
      >= 0xc2 && < 0xe0 => 1,
      >= 0xe0 && < 0xf0 => 2,
      >= 0xf0 && < 0xf5 => 3,
      _ => 0,
    };
    var found = 0;
    while (found < more &&
        i + found + 1 < bytes.length &&
        bytes[i + found + 1] & 0xc0 == 0x80) {
      found++;
    }
    if (more > 0 && found == more) {
      valid++;
      i += more;
    } else {
      broken++;
    }
  }
  return valid > 0 && valid >= broken;
}

/// No Japanese text does without hiragana, and nothing else has them. Lists of
/// goods and names have more katakana.
bool _isJapanese(Uint8List sample, String charset) {
  final text = decodeNamed(sample, charset)!;
  var hiragana = 0;
  var katakana = 0;
  var others = 0;
  var broken = 0;
  for (final unit in text.codeUnits) {
    if (unit >= 0x3041 && unit <= 0x3096) {
      hiragana++;
    } else if (unit >= 0x30a1 && unit <= 0x30fc) {
      katakana++;
    } else if (unit == 0xfffd) {
      broken++;
    } else if (unit >= 0x80) {
      others++;
    }
  }
  // The sample can end within a character, and a book has a few that no standard
  // knows.
  final kana = hiragana + katakana;
  return hiragana >= 5 && kana * 5 >= others && broken <= 1 + kana ~/ 200;
}

/// Russian, Ukrainian, Bulgarian and their neighbors. Greek, Hebrew and Arabic
/// use the same bytes and have words of them too, but the letters that are
/// frequent here are rare there.
bool _isCyrillic(Uint8List sample) {
  const ukrainian = {0xa5, 0xaa, 0xaf, 0xb2, 0xb3, 0xb4, 0xba, 0xbf};
  var high = 0;
  var letters = 0;
  var small = 0;
  var vowels = 0;
  var last = 0;
  var mixed = 0;
  for (var i = 0; i < sample.length; i++) {
    final byte = sample[i];
    if (byte < 0x80) continue;
    high++;
    if (byte < 0xc0 &&
        byte != 0xa8 &&
        byte != 0xb8 &&
        !ukrainian.contains(byte)) {
      continue;
    }
    letters++;
    if (byte >= 0xe0) small++;
    // а, е, и and о.
    if (const {0xe0, 0xe5, 0xe8, 0xee}.contains(byte)) vowels++;
    // ы, ь, э, ю and я.
    if (byte >= 0xfb) last++;
    if (i > 0 && _isAsciiLetter(sample[i - 1]) ||
        i + 1 < sample.length && _isAsciiLetter(sample[i + 1])) {
      mixed++;
    }
  }
  return letters >= 20 &&
      letters * 10 >= high * 9 &&
      small * 10 >= letters * 6 &&
      vowels * 4 >= letters &&
      last * 100 >= letters &&
      mixed * 20 <= letters;
}

bool _isAsciiLetter(int byte) =>
    byte >= 0x41 && byte <= 0x5a || byte >= 0x61 && byte <= 0x7a;

/// Korean and simplified Chinese, whose usual characters are pairs of high bytes.
/// The first byte of a Korean syllable is one of the lower half; the frequent
/// Chinese characters go further.
String? _pairsOf(Uint8List sample) {
  var low = 0;
  var all = 0;
  var strange = 0;
  for (var i = 0; i < sample.length; i++) {
    final byte = sample[i];
    if (byte < 0x80) continue;
    if (i + 1 == sample.length) break;
    final next = sample[++i];
    if (next < 0xa1 || byte < 0xa1) {
      strange++;
    } else if (byte >= 0xb0 && byte <= 0xd7) {
      all++;
      if (byte <= 0xc8) low++;
    } else if (byte != 0xa1 && byte != 0xa3) {
      // Neither punctuation nor wide letters.
      strange++;
    }
  }
  if (all < 12 || strange * 20 > all) return null;
  if (low * 20 >= all * 19) return 'EUC-KR';
  return low * 10 <= all * 9 ? 'GB18030' : null;
}
