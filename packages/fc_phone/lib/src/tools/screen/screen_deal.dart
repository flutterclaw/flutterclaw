import 'package:meta/meta.dart';

import '../../phone/everyday.dart' show AppCare;
import '../../phone/screen_control.dart';
import '../web/page_judge.dart' show asRead, isAboutMoney, namesSum;
import 'screen_change.dart';
import 'screen_picture.dart';
import 'screen_shade.dart';

/// Which button is asked about before it is pressed.
enum ScreenDealKind {
  /// Something goes to other people.
  send,

  /// It costs money, or may.
  pay,

  /// It installs, removes or gives something, or uncovers a secret.
  confirm,
}

/// What pressing one button would do, as the page says it: this is what the user
/// reads, and it has to be the same when the button is pressed.
@immutable
final class ScreenDeal {
  const ScreenDeal._({
    required this.kind,
    required this.appId,
    required this.app,
    required this.button,
    required this.heading,
    required this.place,
    this.person,
    this.text,
    this.sums = const [],
    this.words = const [],
    this.isOn,
  });

  /// What [element] of [screen] would do as a [kind].
  factory ScreenDeal.of(
    ScreenDealKind kind,
    ScreenPicture screen,
    ScreenElement element,
  ) {
    final view = screen.view;
    final page = [
      for (final it in _around(view, element))
        if (!it.isSecret) it,
    ];
    final app = view.appOf(element);
    // It shows messages of many people, and nothing at its top says of whom.
    final isShade = app.id == screenShade.id;
    final person = isShade
        ? null
        : page.where(_isPerson).map((it) => it.name).nonNulls.firstOrNull;
    // WhatsApp marks the name of every chat, so without one this is a page where
    // people are chosen, which looks the same for all of them.
    final isForAnybody =
        isShade || person == null && app.id.startsWith('com.whatsapp');
    return ScreenDeal._(
      kind: kind,
      appId: app.id,
      app: app.name,
      button: element.name ?? element.resource ?? '',
      person: person,
      heading: [
        for (final it in page)
          if (!isShade && it.top < view.height ~/ 6 && !it.isEditable) ?it.name,
      ].take(3).toList(),
      place: isForAnybody || _isLetter(page) ? '' : _placeOf(view, page),
      text: kind == ScreenDealKind.send ? _written(page) : null,
      sums: kind == ScreenDealKind.pay ? _sums(page) : const [],
      words: kind == ScreenDealKind.confirm
          ? _wordsOf(view, page)
          : kind == ScreenDealKind.send && isForAnybody
          ? _near(page, element)
          : const [],
      isOn: element.isChecked ?? switchIn(element, view)?.isChecked,
    );
  }

  final ScreenDealKind kind;
  final String appId;
  final String app;

  /// What is written on it.
  final String button;

  /// Whom it goes to, where the app marks the name of a chat as such.
  final String? person;

  /// What stands at the top of the page.
  final List<String> heading;

  /// The first of these that is no button, without what changes there by itself,
  /// such as "Ana, last seen at 10:15".
  final String place;

  /// What is written and not sent yet, in all fields: a letter has more than
  /// one.
  final String? text;

  /// What the page says about money.
  final List<String> sums;

  /// The texts of the page, for the user to see what they say yes to. When
  /// something is sent from a page that is for anybody, those near the button.
  final List<String> words;

  /// For a switch: whether it is on before it is pressed.
  final bool? isOn;

  /// Tells apart to whom something is sent. Whoever has said yes to a chat once
  /// does not have to do so for each message in the same turn. Null where the
  /// page does not say whom it is with.
  String? get target => switch (person ?? place) {
    '' => null,
    final whom => targetOf(appId, whom),
  };

  static String targetOf(String appId, String whom) =>
      '$appId\n${whom.trim().toLowerCase()}';

  /// Whether this is what the user has read in [other].
  bool isSame(ScreenDeal other) =>
      other.kind == kind &&
      other.appId == appId &&
      other.target == target &&
      other.button == button &&
      other.text == text &&
      other.isOn == isOn &&
      _still(other.words) == _still(words) &&
      other.sums.join('\n') == sums.join('\n');

  /// Codes count down while the user reads.
  static String _still(List<String> words) =>
      words.join('\n').replaceAll(RegExp(r'\d+'), '0');

  static String _placeOf(ScreenView view, List<ScreenElement> page) {
    for (final it in page) {
      if (it.top >= view.height ~/ 6 || it.isEditable || it.isButton) continue;
      final name = it.name?.split(RegExp(r'[,\n·]')).first.trim() ?? '';
      if (name.isNotEmpty) return name;
    }
    return '';
  }

  /// Whom a letter is for is written in it, and the page looks the same for the
  /// next one.
  static bool _isLetter(List<ScreenElement> page) =>
      page.where((it) => it.isEditable && !isSearchField(it)).length > 1;

  static bool _isPerson(ScreenElement it) =>
      !it.isEditable && _personIds.hasMatch(it.resource ?? '');

  static String? _written(List<ScreenElement> page) {
    final texts = [
      for (final it in page)
        if (it.isEditable)
          if (it.text?.trim() case final text? when text.isNotEmpty) text,
    ];
    return texts.isEmpty ? null : texts.join('\n');
  }

  static List<String> _sums(List<ScreenElement> page) => {
    for (final it in page)
      if (!it.isEditable)
        for (final words in [it.text, it.description, ...it.inside].nonNulls)
          if (words.length <= 120 && _hasSum(words)) words.trim(),
  }.take(6).toList();

  static List<String> _wordsOf(ScreenView view, List<ScreenElement> page) => {
    for (final it in page)
      if (!it.isUsable && it.top >= view.height ~/ 6 || view.isDialog)
        if (!it.isEditable) ?it.name,
  }.take(8).toList();

  /// What stands beside [element] and right above it, the nearest last.
  static List<String> _near(List<ScreenElement> page, ScreenElement element) {
    final names = {
      for (final it in page)
        if (!it.isEditable && !it.isButton && it.top < element.y) ?it.name,
    }.toList();
    return names.skip(names.length > 4 ? names.length - 4 : 0).toList();
  }

  static bool _hasSum(String words) =>
      isAboutMoney(words) && RegExp(r'\d').hasMatch(words);
}

/// The window of [view] that [element] is in.
Iterable<ScreenElement> _around(ScreenView view, ScreenElement element) =>
    view.elements.where((it) => it.layer == element.layer);

/// Why a touch of [element] in [view] has to be asked about, or null.
ScreenDealKind? dealOn(ScreenElement element, ScreenView view) {
  final label = element.label;
  // Rows of a list may have a price; only a button with one takes the money.
  // Long words are a message and no name, except on a button.
  if ((element.isButton || label.length <= 80) &&
          isAboutMoney(label, orAmount: element.isButton) ||
      element.inside.any(isDealText) ||
      _agreesToSum(element, view)) {
    return ScreenDealKind.pay;
  }
  // Whoever sends in an app about money sends money.
  if (view.careOf(element) == AppCare.money &&
      (sends(element) || isYes(element))) {
    return ScreenDealKind.pay;
  }
  if (changesOn(element, view)) return ScreenDealKind.confirm;
  return sends(element) ? ScreenDealKind.send : null;
}

/// Whether [element] says no more than yes, on a page that names a sum: a ride
/// is ordered with "Confirm". Nobody pays with the cookies of a shop.
bool _agreesToSum(ScreenElement element, ScreenView view) {
  if (!isYes(element)) return false;
  final page = [
    for (final it in _around(view, element))
      if (!it.isSecret) it.label,
  ];
  return page.any(namesSum) &&
      !page.any((words) => words.toLowerCase().contains('cookie'));
}

/// Whether [element] says no more than yes.
bool isYes(ScreenElement element) =>
    element.isUsable &&
    !element.isEditable &&
    element.isChecked == null &&
    element.label.length <= 40 &&
    element._says(_yesWords);

extension on ScreenElement {
  /// Whether anything it says begins with one of [words].
  bool _says(RegExp words) => [
    text,
    description,
    ...inside,
  ].nonNulls.any((it) => words.hasMatch(asRead(it)));
}

/// Whether [text], which stands on something without a name, is about money.
bool isDealText(String text) =>
    text.length <= 40 && isAboutMoney(text, orAmount: false);

/// Whether [element] is the button that sends something to people.
bool sends(ScreenElement element) {
  if (!element.isUsable || element.isEditable || element.isChecked != null) {
    return false;
  }
  if (_sendIds.hasMatch(element.resource ?? '')) return true;
  // A row can begin with such a word as well, and says more.
  return element.label.length <= 40 && element._says(_sendWords);
}

/// Whether what is written in [field] is only searched for.
bool isSearchField(ScreenElement field) => _searchWords.hasMatch(
  '${field.description ?? ''} ${field.resource ?? ''}'.toLowerCase(),
);

/// How apps call the name above a chat. Names of files are not translated.
final RegExp _personIds = RegExp(
  '^(?:conversation_contact_name|contact_name|chat_name|chat_title|'
  'conversation_title|peer_name|thread_title|header_title|recipient_name)\$',
);

final RegExp _sendIds = RegExp(
  '(?:^|_)send(?:_|\$)(?!.*(?:file|media|location|sticker|contact))',
);

/// In the languages of the app, at the beginning of what a button says.
final RegExp _sendWords = RegExp(
  r'^(?:send|enviar|envía|envie|senden|absenden|envoyer|invia|verzend|verstuur|'
  r'wyślij|gönder|kirim|gửi|odeslat|отправить|надіслати)(?![\p{L}\p{N}])|'
  '^(?:送信|发送|發送|傳送|传送|보내기|전송|إرسال|भेजें|ส่ง)',
  unicode: true,
);

/// The same for what only agrees to what the page says.
final RegExp _yesWords = RegExp(
  r'^(?:ok|okay|yes|confirm|request|accept|agree|ja|bestätig\p{L}*|anforder\p{L}*|'
  r'annehmen|akzeptier\p{L}*|sí|sim|confirmar|solicitar|aceptar|aceitar|oui|'
  r'confirmer|demander|accepter|sì|conferma|richiedi|accetta|bevestig\p{L}*|'
  r'aanvragen|accepteren|tak|potwierdź|zatwierdź|evet|onayla|kabul et|да|'
  r'подтвердить|подтверждаю|принять|так|підтвердити)(?![\p{L}\p{N}])|'
  '^(?:確認|确认|確定|确定|同意|はい|확인|동의|تأكيد|نعم|موافق|पुष्टि|ยืนยัน|ตกลง)',
  unicode: true,
);

final RegExp _searchWords = RegExp(
  r'(?<!\p{L})(?:search|buscar|busca|such|recherch|cerca|pesquis|zoek|szuk|ara|'
  r'cari|tìm|hledat|query|поиск|искать|найти|пошук|шукати)|'
  '検索|搜索|搜尋|검색|بحث|खोज|ค้นหา',
  unicode: true,
);
