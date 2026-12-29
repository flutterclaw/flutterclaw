import 'package:meta/meta.dart';

import '../../phone/screen_control.dart';
import '../web/page_judge.dart' show isAboutMoney;
import 'screen_picture.dart';

/// Which button is asked about before it is pressed.
enum ScreenDealKind {
  /// Something goes to other people.
  send,

  /// It costs money, or may.
  pay,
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
  });

  /// What [element] of [screen] would do as a [kind].
  factory ScreenDeal.of(
    ScreenDealKind kind,
    ScreenPicture screen,
    ScreenElement element,
  ) {
    final view = screen.view;
    final page = [
      for (final it in view.elements)
        if (it.layer == element.layer && !it.isSecret) it,
    ];
    final person = page.where(_isPerson).map((it) => it.name).nonNulls;
    return ScreenDeal._(
      kind: kind,
      appId: view.appId,
      app: view.app,
      button: element.name ?? element.resource ?? '',
      person: person.firstOrNull,
      heading: [
        for (final it in page)
          if (it.top < view.height ~/ 6 && !it.isEditable) ?it.name,
      ].take(3).toList(),
      place: _placeOf(view, page),
      text: kind == ScreenDealKind.send ? _written(page) : null,
      sums: kind == ScreenDealKind.pay ? _sums(page) : const [],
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

  /// What is written and not sent yet.
  final String? text;

  /// What the page says about money.
  final List<String> sums;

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
      other.target == target &&
      other.button == button &&
      other.text == text &&
      other.sums.join('\n') == sums.join('\n');

  static String _placeOf(ScreenView view, List<ScreenElement> page) {
    for (final it in page) {
      if (it.top >= view.height ~/ 6 || it.isEditable || it.isButton) continue;
      final name = it.name?.split(RegExp(r'[,\n·]')).first.trim() ?? '';
      if (name.isNotEmpty) return name;
    }
    return '';
  }

  static bool _isPerson(ScreenElement it) =>
      !it.isEditable && _personIds.hasMatch(it.resource ?? '');

  static String? _written(List<ScreenElement> page) => page
      .where((it) => it.isEditable && (it.text ?? '').trim().isNotEmpty)
      .map((it) => it.text!.trim())
      .firstOrNull;

  static List<String> _sums(List<ScreenElement> page) => {
    for (final it in page)
      if (!it.isEditable)
        for (final words in [it.text, it.description, ...it.inside].nonNulls)
          if (words.length <= 120 && _hasSum(words)) words.trim(),
  }.take(6).toList();

  static bool _hasSum(String words) =>
      isAboutMoney(words) && RegExp(r'\d').hasMatch(words);
}

/// Why a touch of [element] has to be asked about, or null.
ScreenDealKind? dealOn(ScreenElement element) {
  final label = element.label;
  // Rows of a list may have a price; only a button with one takes the money.
  if (label.length <= 80 && isAboutMoney(label, orAmount: element.isButton) ||
      element.inside.any(isDealText)) {
    return ScreenDealKind.pay;
  }
  return sends(element) ? ScreenDealKind.send : null;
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
  return element.label.length <= 40 &&
      [element.text, element.description, ...element.inside].nonNulls.any(
        (words) => _sendWords.hasMatch(words.trim().toLowerCase()),
      );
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

final RegExp _searchWords = RegExp(
  r'(?<!\p{L})(?:search|buscar|busca|such|recherch|cerca|pesquis|zoek|szuk|ara|'
  r'cari|tìm|hledat|query|поиск|искать|найти|пошук|шукати)|'
  '検索|搜索|搜尋|검색|بحث|खोज|ค้นหา',
  unicode: true,
);
