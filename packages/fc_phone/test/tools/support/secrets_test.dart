import 'package:fc_phone/src/tools/support/secrets.dart';
import 'package:test/test.dart';

void main() {
  test('knows a field for codes and card numbers in many languages', () {
    for (final label in [
      'Card number',
      'Credit card no.',
      'CVV',
      'Card security code (CVC)',
      'Enter the 6-digit code',
      'One-time password',
      'Kartennummer',
      'Prüfziffer',
      'Bestätigungscode',
      'Número de tarjeta',
      'Código de seguridad',
      'Número do cartão',
      'Código de verificação',
      'Numéro de carte',
      'Code de vérification',
      'Numero della carta',
      'Numer karty',
      'Kart numarası',
      'Номер карты',
      'Код подтверждения',
      'カード番号',
      '認証コード',
      '银行卡号',
      '验证码',
      '카드 번호',
      '인증번호',
      'رقم البطاقة',
      'सत्यापन कोड',
      'Password',
      'Passwort wiederholen',
      'Contraseña',
      'Senha',
      'Mot de passe',
      'Hasło',
      'Şifre',
      'Пароль',
      'パスワード',
      '密码',
      '비밀번호',
      'كلمة المرور',
      'पासवर्ड',
    ]) {
      expect(asksForSecret(label), isTrue, reason: label);
    }
  });

  test('knows what only sounds like it', () {
    for (final label in [
      'Phone number for the verification code',
      'E-Mail für den Bestätigungscode',
      'Teléfono: recibirás un código de verificación',
      '手机号，用于接收验证码',
      'PIN code',
      'Postal code',
      '5-digit zip code',
      'Booking confirmation code',
      'Discount code',
      'Order number',
      'Message to put on the card',
      'Name on card',
      'E-mail, to reset your password',
      'Compass',
      'O que desenhar',
    ]) {
      expect(asksForSecret(label), isFalse, reason: label);
    }
  });

  test('takes card numbers out of a text', () {
    expect(
      withoutCardNumbers('Card 4242 4242-42424242, order 9400 1000 0000 0000.'),
      'Card [card number], order 9400 1000 0000 0000.',
    );
    const others = 'IMEI 353012093454321, 12.4242424242424242, +34 600 000 000';
    expect(withoutCardNumbers(others), others);
  });

  test('knows a card number by its last digit', () {
    for (final number in [
      '4242 4242 4242 4242',
      '5555-5555-5555-4444',
      '378282246310005',
      '30569309025904',
      '6011111111111117',
      '3530111333300000',
    ]) {
      expect(isCardNumber(number), isTrue, reason: number);
    }
    for (final number in [
      '4242 4242 4242 4241',
      '+34 600 000 000',
      '2026-12-27',
      // The code on a product, right as such.
      '4000000000006',
      '9400 1000 0000 0000 0000 00',
      '',
    ]) {
      expect(isCardNumber(number), isFalse, reason: number);
    }
  });
}
