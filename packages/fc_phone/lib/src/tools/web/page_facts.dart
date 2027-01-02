import 'package:fc_core/fc_core.dart';

import '../support/output.dart';

/// What the script of the page says about one element. A page can lie about all
/// of it, but only about itself.
extension type PageFacts(JsonMap json) {
  String get role => oneLineOf(json.str('role') ?? '', 40);
  String get name => json.str('name') ?? '';
  String get type => json.str('type') ?? '';
  String get host => oneLineOf(json.str('host') ?? '', 260);

  /// The page the element is on.
  Uri? get address => Uri.tryParse(json.str('address') ?? '');

  /// Where a link leads, or empty.
  String get link => json.str('link') ?? '';

  /// Where a link leads that its page marks as a download, or empty. It has no
  /// [link] then.
  String get file => json.str('file') ?? '';

  /// A [link] as it is written in the page.
  String get linkText => json.str('linkText') ?? '';

  /// A link that its page marks as a tab, a fold or a menu.
  bool get isSwitch => json.flag('isSwitch');

  /// Whether the link opens a window of its own.
  bool get opensWindow => json.flag('opensWindow');

  /// Where a frame comes from that nothing can be read of, or empty.
  String get frame => json.str('frame') ?? '';
  bool get isDownload => json.flag('isDownload');
  bool get isDisabled => json.flag('isDisabled');

  /// Whether text can be put there or an option be chosen.
  bool get isEditable => json.flag('isEditable');

  /// A password, a code or the number of a card.
  bool get isSecret => json.flag('isSecret');

  /// Sends its form.
  bool get isSubmit => json.flag('isSubmit');
  bool get hasForm => json.flag('hasForm');

  /// Its form does nothing but open an address.
  bool get isGetForm => json.flag('isGetForm');

  /// Its form, or else the page, asks for something secret.
  bool get hasSecrets => json.flag('hasSecrets');

  /// The page has a field, other than for searching, that text can be put into.
  bool get hasFields => json.flag('hasFields');
  bool get isSearch => json.flag('isSearch');

  /// Opens or closes something on the page.
  bool get opens => json.flag('opens');
  bool get isInOverlay => json.flag('isInOverlay');
  bool get isAboutCookies => json.flag('isAboutCookies');

  /// The name of the button that Enter presses, or empty.
  String get enters => json.str('enters') ?? '';

  bool get isText =>
      isEditable && !const {'checkbox', 'radio', 'file'}.contains(type);
}
