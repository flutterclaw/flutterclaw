import 'dart:async';

import 'package:fc_phone/fc_phone.dart';
import 'package:logging/logging.dart';

final Logger _log = Logger('app.device.web');

/// What happens on a page, up to a limit: a page can ask and open windows in an
/// endless loop, and blocks itself and us with it.
final class PageNews {
  PageNews({required this._onTooMuch});

  static const int _most = 60;

  /// A page can have hundreds of parts that are refused, such as all of its
  /// advertising. They hold up nobody, and the first ones say enough.
  static const int _mostRefusals = 20;

  final void Function() _onTooMuch;
  final StreamController<WebNews> _news = StreamController.broadcast();
  int _heard = 0;
  int _refused = 0;

  Stream<WebNews> get stream => _news.stream;

  /// Counts from zero, because the agent has done something.
  void startOver() => _heard = _refused = 0;

  void tellRefusal(Uri address) {
    if (_news.isClosed || ++_refused > _mostRefusals) return;
    _news.add(WebNews(WebNewsKind.refused, '', address: address));
  }

  void tell(WebNewsKind kind, String text, [Uri? address]) {
    if (_news.isClosed) return;
    if (++_heard > _most) {
      _log.info('A page does not stop asking and is closed');
      _onTooMuch();
      return;
    }
    _news.add(WebNews(kind, shortened(text, 1000), address: address));
  }

  /// Said whatever was said before.
  void tellCrash() {
    if (!_news.isClosed) _news.add(const WebNews(WebNewsKind.crashed, ''));
  }

  // Not awaited: it completes when the last listener has gone.
  void close() => unawaited(_news.close());
}

/// At most [most] characters of what a page says, and never half of one.
String shortened(String text, int most) {
  if (text.length <= most) return text;
  final isHalf = text.codeUnitAt(most - 1) & 0xfc00 == 0xd800;
  return '${text.substring(0, isHalf ? most - 1 : most)}…';
}
