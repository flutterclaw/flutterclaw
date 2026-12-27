/// Words in front of a field for a card number, its code, a password or a code
/// that proves who somebody is.
///
/// A phone or an address named before them means another field, even if a code
/// will be sent there. The page script uses the same pattern, so it keeps to
/// what Dart and JavaScript have in common and has no slash.
const String secretWords =
    '^(?:(?!phone|mobile|mail|tel[eé]f|handy|celular|correo|телефон|почт|電話|'
    r'メール|手机|手機|邮|郵|전화|메일|هاتف|بريد)[\s\S])*?(?:'
    'card.{0,4}num|card no|kartennummer|kaartnummer|kart numara|'
    '(?:n[úu]mero|num[ée]ro|numer|номер).{0,9}(?:tarjeta|cart|kart|карт)|'
    'カード番号|卡号|卡號|카드 ?번호|رقم البطاقة|कार्ड नंबर|'
    r'\bcv[vcn]\b|\bcsc\b|security code|sicherheitscode|'
    'pr[üu]f(?:nummer|ziffer)|c[óo]digo.{0,4}segur|code de sécurité|'
    'cryptogramme|codice.{0,4}sicurezza|beveiligingscode|kod.{0,4}bezpiecz|'
    'güvenlik kod|код безопасн|セキュリティコード|安全[码碼]|보안 ?코드|رمز الأمان|'
    'verification code|one.?time (?:pass|code|pin)|passcode|'
    r'\botp\b|\d.?digit (?:security |verification )?code|'
    'bestätigungscode|einmal(?:code|passwort|kennwort)|'
    'c[óo]digo.{0,4}verifica|code de vérif|codice.{0,4}verifica|'
    'verificatiecode|kod weryfik|doğrulama kod|код подтвержд|確認コード|'
    '認証コード|验证码|驗證碼|인증 ?번호|رمز التحقق|सत्यापन कोड|'
    // Hidden on most pages, until somebody wants to see what they type.
    'passwor[dt]|kennwort|contraseña|mot de passe|wachtwoord|пароль|パスワード|'
    r'\bsenha\b|\bhasło|şifre|\bheslo\b|passord|lösenord|adgangskode|'
    'salasana|jelszó|parolă|mật khẩu|kata sandi|密码|密碼|비밀번호|รหัสผ่าน|סיסמ|'
    'كلمة (?:المرور|السر)|पासवर्ड)';

/// Digits as on the cards of the large companies.
const String cardDigits =
    r'^(?:4\d{15}(?:\d{3})?|5[1-5]\d{14}|2[2-7]\d{14}|3[47]\d{13}|'
    r'3[0689]\d{12}|35\d{14}|6[0245]\d{14,17})$';

final RegExp _secretWords = RegExp(
  secretWords,
  caseSensitive: false,
  unicode: true,
);
final RegExp _cardDigits = RegExp(cardDigits);

/// Whether a field called [label] is for something only the user may type.
bool asksForSecret(String label) => _secretWords.hasMatch(label);

final RegExp _manyDigits = RegExp(r'(?<![\d.,])\d(?:[ -]?\d){12,18}(?!\d)');

/// [text] without the numbers of cards, which pages like to repeat outside of
/// their fields.
String withoutCardNumbers(String text) => text.replaceAllMapped(
  _manyDigits,
  (match) => isCardNumber(match[0]!) ? '[card number]' : match[0]!,
);

/// Whether [text] is the number of a card, the last digit of which checks the
/// others.
bool isCardNumber(String text) {
  final digits = text.replaceAll(RegExp(r'[\s-]'), '');
  if (!_cardDigits.hasMatch(digits)) return false;
  var sum = 0;
  for (var i = 0; i < digits.length; i++) {
    final digit = int.parse(digits[digits.length - 1 - i]) * (i.isOdd ? 2 : 1);
    sum += digit > 9 ? digit - 9 : digit;
  }
  return sum % 10 == 0;
}
