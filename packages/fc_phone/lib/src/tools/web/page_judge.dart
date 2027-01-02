import 'page_facts.dart';

/// What using an element of a page means for the user.
enum Deed {
  /// Shows something. Opening an address could do the same.
  look,

  /// Changes something at the site or sends something to it.
  act,

  /// Signs in with an account the user has.
  signIn,

  /// Is about money or what becomes of an account.
  commit,

  /// Never done by an agent.
  never,
}

typedef Judgement = ({Deed deed, String reason});

/// Judges a tap.
///
/// The rule: what an address alone could do, and what only opens, closes or
/// moves something on the page, is looking. Everything else is acting, also
/// when we do not know what it is. Among that, what names money or an account,
/// or stands next to a password or a card number, is a commitment. A page that
/// calls something harmless what is not gains nothing: it could do it without
/// being touched.
///
/// A link is opened by its address and not tapped, so it is judged only when it
/// opens a part of its page, or when the user is asked about the tap.
Judgement judgeTap(PageFacts it) {
  final label = it.name.toLowerCase();
  if (it.isText) return (deed: Deed.look, reason: 'It is a field.');
  if (isAboutMoney(label)) {
    return (deed: Deed.commit, reason: 'It is about money.');
  }
  if (_account.hasMatch(label)) {
    return (deed: Deed.commit, reason: 'It is about an account.');
  }
  if (_signIn.hasMatch(label)) {
    return (deed: Deed.signIn, reason: 'It signs in.');
  }
  if (it.isAboutCookies && it.isInOverlay) {
    return (deed: Deed.look, reason: 'It answers a question about cookies.');
  }
  if (it.opens || it.isSwitch || it.role == 'tab') {
    return (deed: Deed.look, reason: 'It opens or closes something.');
  }
  if (it.hasSecrets && (it.isSubmit || !it.hasForm)) {
    return (
      deed: Deed.commit,
      reason: 'It stands with a password or a card number.',
    );
  }
  if (it.isGetForm && !it.hasSecrets) {
    return (deed: Deed.look, reason: 'Its form only opens an address.');
  }
  if (it.isSearch) return (deed: Deed.look, reason: 'It searches.');
  final words = label.replaceAll(_noWord, ' ').trim();
  // Outside of an overlay the same words may take something out of a cart.
  if (it.isInOverlay && (_closing.contains(words) || label.trim() == '×')) {
    return (deed: Deed.look, reason: 'It closes something.');
  }
  if (!it.hasForm &&
      (_showing.contains(words) ||
          // In front of fields these words send what is in them.
          _moving.contains(words) && !it.hasFields)) {
    return (deed: Deed.look, reason: 'It shows more.');
  }
  return (deed: Deed.act, reason: 'It may change something at the site.');
}

/// Judges putting text into a field or choosing an option.
Judgement judgeTyping(PageFacts it) {
  if (it.isSecret) {
    return (
      deed: Deed.never,
      reason: 'Passwords, codes and card numbers are only for the user.',
    );
  }
  if (it.type == 'file') {
    return (deed: Deed.act, reason: 'It sends a file to the site.');
  }
  if (it.isSearch || it.isGetForm && !it.hasSecrets) {
    return (deed: Deed.look, reason: 'It searches.');
  }
  return (deed: Deed.act, reason: 'It gives something to the site.');
}

/// Judges pressing Enter in a field, which presses the button of its form.
Judgement judgeEnter(PageFacts it) {
  final button = it.enters.toLowerCase();
  if (isAboutMoney(button)) {
    return (deed: Deed.commit, reason: 'Enter pays there.');
  }
  if (_account.hasMatch(button)) {
    return (deed: Deed.commit, reason: 'Enter is about an account there.');
  }
  if (_signIn.hasMatch(button)) {
    return (deed: Deed.signIn, reason: 'Enter signs in there.');
  }
  if (it.hasSecrets) {
    return (
      deed: Deed.commit,
      reason: 'It stands with a password or a card number.',
    );
  }
  return (deed: Deed.act, reason: 'Enter sends what is in the form.');
}

/// Whether the words of a button are about spending money, or with [orAmount]
/// name a sum.
bool isAboutMoney(String label, {bool orAmount = true}) {
  final text = asRead(label);
  return _money.hasMatch(text) || orAmount && _amount.hasMatch(text);
}

/// Whether [text] names a sum of money.
bool namesSum(String text) => _amount.hasMatch(asRead(text));

/// Whether [text] names the sum of everything.
bool namesTotal(String text) => namesSum(text) && _total.hasMatch(asRead(text));

/// [label] as somebody reads it, in small letters: without marks nobody sees,
/// such as a soft hyphen, which would hide a word from us, and with ordinary
/// spaces.
String asRead(String label) => label
    .replaceAll(_unseen, '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim()
    .toLowerCase();

final RegExp _unseen = RegExp(r'\p{Cf}', unicode: true);

final RegExp _noWord = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

/// An amount of money, whatever the language.
final RegExp _amount = RegExp(
  r'(?:[$€£¥￥₹₽₩₺₴₫฿₪₱]|\b(?:usd|eur|gbp|chf|brl|ars|mxn|jpy|cny|inr|pln|kr|zł)\b)\s?\d'
  r'|\d[\d.,]*\s?(?:[$€£¥￥円₹₽₩₺₴₫฿₪₱]|(?:usd|eur|gbp|chf|brl|ars|mxn|jpy|cny|inr|pln|kr|zł)\b)',
  unicode: true,
);

final RegExp _total = _stems(
  r'total|grand total|amount due|to pay|gesamt|summe|endbetrag|zu zahlen|'
      r'importe|suma|montant|à payer|importo|totaal|te betalen|razem|do zapłaty|'
      r'toplam',
  'итог|всего|к оплате|合計|总计|总额|合计|總計|합계|총액|المجموع|الإجمالي|कुल',
);

/// Beginnings of words. A language that is missing here is asked about as an
/// ordinary action, never treated as looking.
RegExp _stems(String latin, String other) =>
    RegExp('(?<!\\p{L})(?:$latin)|$other', unicode: true);

final RegExp _money = _stems(
  // English, German, Spanish and Portuguese, French, Italian, Dutch, Polish,
  // Turkish.
  r'pay(?!ment method)|buy|purchas|order now|place\W.*order|complete\W.*order|check\s?out|subscribe|donat|bid\b|'
      r'book now|reserve|transfer|withdraw|deposit|send money|top up|'
      r'(?:jetzt )?(?:kauf|bezahl|zahl|bestell|buch)|kostenpflichtig|abonnier|spende|überweis|einzahl|auszahl|'
      r'pag(?:ar|a\b|ue|o\b|amento)|compr(?:ar|a\b|e\b)|pedir|finalizar|suscrib|assin(?:ar|e)|don(?:ar|a\b|ate)|reserv|transfer|retirar|'
      r'payer|achet|command(?:er|ez)|abonn|faire un don|virement|'
      r'acquist|ordina|iscriv|bonific|preleva|'
      r'betal|koop|kopen|bestel|doneer|overmak|'
      r'zapłać|kup\b|zamów|zamaw|subskryb|przelew|'
      r'öde|satın al|sipariş|bağış|abone',
  'купить|оплат|заказ|подпис|перев(?:од|ести)|購入|購買|购买|支払|支付|付款|注文|下单|下單|订阅|訂閱|結帳|结账|振込|轉帳|转账|'
      '구매|결제|주문|구독|송금|شراء|ادفع|اشتر|खरीद|भुगतान',
);

final RegExp _signIn = _stems(
  r'sign\s?in|log\s?(?:in|on)|continue with (?:google|apple|facebook|microsoft|github)|'
      r'anmeld|einlogg|weiter mit (?:google|apple|facebook|microsoft|github)|'
      r'inici(?:ar|a) sesi|entrar|se connecter|connexion|accedi|inlogg|zaloguj|giriş yap',
  'войти|ログイン|登录|登入|로그인|تسجيل الدخول|लॉग इन',
);

/// What becomes of an account, and who may use it.
final RegExp _account = _stems(
  r'sign\s?(?:up|out)|log\s?(?:out|off)|register|create\W.*account|(?:delete|close|deactivate)\W.*account|'
      r'change\W.*password|reset\W.*password|verify|authori[sz]e|allow access|'
      r'registrier|konto|abmeld|passwort|'
      r'regístr|registr|crear cuenta|eliminar cuenta|cerrar sesi|contrase|criar conta|excluir conta|cadastr|sair\b|senha|'
      r's.inscrire|inscription|créer un compte|supprimer le compte|mot de passe|déconn|'
      r'crea account|elimina account|esci\b|aanmeld|uitlogg|wachtwoord|'
      r'zarejestruj|utwórz konto|wyloguj|hasło|kayıt ol|üye ol|çıkış',
  'регистр|аккаунт|выйти|парол|登録|アカウント|注册|註冊|账号|帳號|가입|계정|'
      'تسجيل(?! الدخول)|حساب|खाता',
);

const Set<String> _closing = {
  'close', 'dismiss', 'not now', 'no thanks', 'no thank you', 'later', //
  'maybe later', 'skip', 'x', 'schließen', 'nicht jetzt', 'nein danke',
  'später', 'cerrar', 'ahora no', 'no gracias', 'más tarde', 'fechar',
  'agora não', 'não obrigado', 'mais tarde', 'fermer', 'pas maintenant',
  'non merci', 'plus tard', 'chiudi', 'non ora', 'no grazie', 'sluiten',
  'nee bedankt', 'zamknij', 'nie teraz', 'kapat', 'закрыть', '閉じる', '关闭',
  '關閉', '닫기', 'إغلاق', 'बंद करें',
};

const Set<String> _showing = {
  'more', 'show more', 'load more', 'see more', 'read more', 'view more', //
  'view all', 'see all', 'show all', 'show less', 'expand', 'filter',
  'filters', 'sort', 'menu', 'play', 'pause', 'mehr', 'mehr anzeigen',
  'mehr laden', 'alle anzeigen', 'weiterlesen', 'filtern', 'menü', 'más',
  'ver más', 'mostrar más', 'cargar más', 'ver todo', 'leer más', 'filtrar',
  'ordenar', 'menú', 'mais', 'ver mais', 'mostrar mais', 'carregar mais',
  'ver tudo', 'plus', 'voir plus', 'afficher plus', 'tout voir', 'filtrer',
  'trier', 'altro', 'mostra altro', 'vedi tutto', 'meer', 'meer tonen',
  'więcej', 'pokaż więcej', 'daha fazla', 'ещё', 'показать ещё', 'もっと見る',
  '更多', '加载更多', '더보기',
};

const Set<String> _moving = {
  'next', 'previous', 'prev', 'back', 'next page', 'previous page', //
  'weiter', 'zurück', 'vor', 'siguiente', 'anterior', 'próximo', 'próxima',
  'suivant', 'précédent', 'successivo', 'precedente', 'volgende', 'vorige',
  'następny', 'poprzedni', 'sonraki', 'önceki', 'далее', 'назад', '次へ',
  '前へ', '下一页', '上一页', '다음', '이전',
};
