import 'package:fc_core/fc_core.dart';
import 'package:html/dom.dart';

import '../web/html_text.dart';

/// The text of an email that an agent sends.
///
/// Of HTML only what its reader sees is left, so that the card can show all that
/// is sent: no scripts, no comments, nothing hidden.
final class WrittenLetter {
  const WrittenLetter._(this.text, {this.html, this.addresses = const []});

  /// Reads `body` of [arguments], in the same way for the card and for sending.
  factory WrittenLetter.of(JsonMap arguments) {
    final body = arguments.str('body') ?? '';
    // Too long to be read for a card. It is not sent either.
    return !arguments.flag('html') || body.length > maxHtml
        ? WrittenLetter._(body)
        : _clean(body);
  }

  static const int maxHtml = 200000;

  /// As text, with the addresses of links. HTML is sent with it, for programs
  /// that show none.
  final String text;

  /// Null for plain text.
  final String? html;

  /// Where pictures and links lead that [text] does not show.
  final List<String> addresses;

  static WrittenLetter _clean(String source) {
    final body = visibleLetter(source);
    if (body == null) return const WrittenLetter._('', html: '');
    final addresses = <String>{};
    final open = <Node>[body];
    while (open.isNotEmpty) {
      final node = open.removeLast();
      for (final child in [...node.nodes]) {
        if (child is Element) {
          _cleanAttributes(child);
          addresses.addAll([
            ?child.attributes['href'],
            ?child.attributes['src'],
          ]);
          open.add(child);
        } else if (child is! Text) {
          child.remove();
        }
      }
    }
    final html = body.innerHtml.trim();
    final text = readLetter((html: html, base: Uri.parse('about:blank')))
        .markdown;
    return WrittenLetter._(
      text,
      html: html,
      addresses: [
        for (final address in addresses)
          if (!text.contains(address)) address,
      ],
    );
  }

  static void _cleanAttributes(Element element) {
    final name = element.localName;
    element.attributes.removeWhere((key, value) {
      final attribute = '$key'.toLowerCase();
      return switch (attribute) {
        'href' => name != 'a' || !_isLink(value.trim(), element.text.trim()),
        'src' => name != 'img' || !_isWeb(value.trim()),
        // The card shows it as part of the text.
        'alt' => name != 'img',
        'style' => _loads.hasMatch(value),
        _ => !_looks.contains(attribute) || value.length > 60,
      };
    });
  }

  static bool _isWeb(String address) {
    final url = Uri.tryParse(address);
    return url != null &&
        (url.isScheme('http') || url.isScheme('https')) &&
        url.host.isNotEmpty;
  }

  /// Another address than the one that is written there would not be seen.
  static bool _isLink(String address, String text) =>
      _isWeb(address) || address.toLowerCase() == 'mailto:$text'.toLowerCase();

  /// A style can load something, and hide what it says from a simple look.
  static final RegExp _loads = RegExp(
    r'[\\@]|/\*|url|image|expression',
    caseSensitive: false,
  );

  static const Set<String> _looks = {
    'align', 'valign', 'bgcolor', 'color', 'size', 'face', 'width', 'height', //
    'border', 'cellpadding', 'cellspacing', 'colspan', 'rowspan', 'dir', 'lang',
    'start', 'type',
  };
}
