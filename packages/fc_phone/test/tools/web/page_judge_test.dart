import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/src/tools/web/page_facts.dart';
import 'package:fc_phone/src/tools/web/page_judge.dart';
import 'package:test/test.dart';

Deed _tap(String name, [JsonMap more = const {}]) =>
    judgeTap(PageFacts({'role': 'button', 'name': name, ...more})).deed;

void main() {
  test('money and accounts are commitments in every language we know', () {
    for (final name in [
      'Buy now', 'Pay', 'Place your order', 'Complete order', 'Check out', //
      'Checkout', 'Subscribe', 'Donate', 'Book now', 'Transfer', '€ 12,99',
      'Weiter für 4,99 €', r'Continue $5', 'Jetzt kaufen', 'Zahlungspflichtig',
      'Kostenpflichtig bestellen', 'Comprar', 'Pagar ahora', 'Finalizar',
      'Acheter', 'Payer', 'Commander', 'Acquista', 'Bestellen', 'Zapłać',
      'Satın al', 'Купить', 'Оплатить', '購入する', '立即购买', '결제하기',
      'Create an account', 'Delete my account', 'Sign up', 'Log out',
      'Konto löschen', 'Registrarse', 'Change password', 'Authorize',
      'Allow access', 'Verify', 'Регистрация', '注册', '회원가입', 'تسجيل',
    ]) {
      expect(_tap(name), Deed.commit, reason: name);
    }
  });

  test('signing in is told apart from what becomes of an account', () {
    for (final name in [
      'Sign in', 'Log in', 'Login', 'Anmelden', 'Iniciar sesión', //
      'Se connecter', 'Войти', '登录', '로그인', 'تسجيل الدخول',
      'Continue with Google',
    ]) {
      expect(_tap(name), Deed.signIn, reason: name);
      expect(
        _tap(name, {'hasSecrets': true, 'isSubmit': true}),
        Deed.signIn,
        reason: name,
      );
      expect(
        judgeEnter(PageFacts({'enters': name, 'hasSecrets': true})).deed,
        Deed.signIn,
        reason: name,
      );
    }
    expect(_tap('Sign in and pay'), Deed.commit);
  });

  test('a link that its page marks as a tab only shows something', () {
    const mark = {'role': 'link', 'isSwitch': true};
    expect(_tap('Reviews', mark), Deed.look);
    expect(_tap('Reviews', {'role': 'link'}), Deed.act);
    expect(_tap('Pay now', mark), Deed.commit);
    expect(_tap('Delete my account', mark), Deed.commit);
    expect(_tap('Log in', mark), Deed.signIn);
  });

  test('what we do not know is an action', () {
    for (final name in [
      'Send', 'Post', 'Like', 'Follow', 'Delete', 'Save', 'OK', 'Yes', //
      'Remove', '', 'Ghjkl', 'Cancel booking', 'Cancel',
    ]) {
      expect(_tap(name), Deed.act, reason: name);
    }
  });

  test('a harmless word does not help where it can do harm', () {
    expect(_tap('Show more'), Deed.look);
    expect(_tap('Show more', {'hasForm': true}), Deed.act);
    expect(_tap('Next'), Deed.look);
    expect(_tap('Next', {'hasFields': true}), Deed.act);
    // On a line of a cart this takes the thing out.
    expect(_tap('×'), Deed.act);
    expect(_tap('×', {'isInOverlay': true}), Deed.look);
    expect(_tap('Buy', {'opens': true}), Deed.commit);
    expect(
      _tap('Accept for 2 €', {'isInOverlay': true, 'isAboutCookies': true}),
      Deed.commit,
    );
  });

  test('a button next to a password is a commitment, whatever it says', () {
    expect(_tap('Go', {'hasSecrets': true, 'isSubmit': true}), Deed.commit);
    expect(_tap('Go', {'hasSecrets': true}), Deed.commit);
    expect(
      _tap('Go', {
        'hasSecrets': true,
        'isSubmit': true,
        'hasForm': true,
        'isGetForm': true,
      }),
      Deed.commit,
    );
    expect(_tap('Go', {'isSubmit': true, 'isGetForm': true}), Deed.look);
  });

  test('typing is looking only where it searches, and never for secrets', () {
    Deed typing(JsonMap facts) => judgeTyping(PageFacts(facts)).deed;
    expect(typing({'isEditable': true}), Deed.act);
    expect(typing({'isSearch': true}), Deed.look);
    expect(typing({'isGetForm': true}), Deed.look);
    expect(typing({'isGetForm': true, 'hasSecrets': true}), Deed.act);
    expect(typing({'isSearch': true, 'isSecret': true}), Deed.never);
    expect(typing({'type': 'file', 'isSearch': true}), Deed.act);
  });

  test('ordinary words are not taken for money', () {
    for (final word in ['Send', 'Repay-free', 'Birthday', 'Update', 'Kuppel']) {
      expect(isAboutMoney(word), isFalse, reason: word);
    }
  });
}
