import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../../phone/web_view.dart';
import '../support/output.dart';
import '../support/tool_error.dart';
import 'browser_page.dart';
import 'web_addresses.dart';
import 'web_gate.dart';

final Logger _log = Logger('fc.phone.web');

/// The open pages, one for each conversation.
///
/// A page takes a lot of memory. It is closed when nobody used it for a while,
/// when the system runs short, and when another conversation needs the place.
final class BrowserPages {
  BrowserPages(this._addresses, {this._idle = const Duration(minutes: 10)});

  static const int _most = 3;

  final WebAddresses _addresses;
  final Duration _idle;

  /// The least recently used first.
  final Map<String, _OpenPage> _open = {};

  /// Why a conversation has no page any more, for the next call.
  final Map<String, String> _farewells = {};
  final Mutex _opening = Mutex();

  /// Whether a page is being made, which needs the gate as much as an open one.
  bool _isOpening = false;
  WebGate? _gate;
  StreamSubscription<void>? _warnings;

  int get length => _open.length;

  /// The host of the page of [conversation], for somebody who only asks. Null
  /// when it has none.
  String? hostOf(String conversation) => switch (_open[conversation]?.page) {
    final page? when !page.isGone => present(page.host),
    _ => null,
  };

  /// The page of [conversation]. Throws when it has none.
  BrowserPage of(String conversation) {
    final page = _open.remove(conversation);
    if (page != null && !page.page.isGone) {
      _open[conversation] = page;
      _wait(conversation, page);
      return page.page;
    }
    if (page != null) {
      _open[conversation] = page;
      unawaited(_close(conversation, 'The system closed the page.'));
    }
    final farewell = _farewells[conversation];
    throw PhoneToolError(
      '${farewell ?? 'No page is open.'} Open one with browser_navigate.',
      // It holds the last address, which the page could choose.
      wasExecuted: farewell != null,
    );
  }

  /// The page of [conversation], a new one if it has none. Pages of the same
  /// [profile] share what sites remember.
  Future<BrowserPage> openFor(
    String conversation, {
    required String profile,
    required WebViews views,
  }) => _opening.run(() async {
    if (_open[conversation] case final page? when !page.page.isGone) {
      return of(conversation);
    }
    await _close(conversation, '');
    while (_open.length >= _most) {
      final idle = _open.entries.where((entry) => !entry.value.page.isBusy);
      if (idle.isEmpty) {
        throw const PhoneToolError(
          'Other conversations are using all pages. Try again in a minute.',
        );
      }
      await _close(
        idle.first.key,
        'The page was closed because another conversation needed one.',
      );
    }
    final BrowserPage page;
    _isOpening = true;
    try {
      final gate = _gate ??= await WebGate.open(_addresses);
      _warnings ??= views.memoryWarnings.listen((_) => _saveMemory());
      page = BrowserPage(
        await views.open(
          profile: profile,
          allows: _addresses.allows,
          proxy: gate.address,
          homeHosts: _addresses.allowedHosts,
        ),
        _addresses,
      );
    } on Object {
      _isOpening = false;
      await _rest();
      rethrow;
    }
    _isOpening = false;
    _farewells.remove(conversation);
    final open = _open[conversation] = _OpenPage(page);
    _wait(conversation, open);
    return page;
  });

  void _wait(String conversation, _OpenPage open) {
    open.timer?.cancel();
    open.timer = Timer(_idle, () {
      if (open.page.isBusy) {
        _wait(conversation, open);
        return;
      }
      unawaited(
        _close(
          conversation,
          'The page was closed after ${_idle.inMinutes} minutes without use.',
        ),
      );
    });
  }

  void _saveMemory() {
    for (final MapEntry(:key, :value) in _open.entries.toList()) {
      if (value.page.isBusy) continue;
      unawaited(
        _close(key, 'The page was closed because the phone ran out of memory.'),
      );
    }
  }

  Future<void> _close(String conversation, String why) async {
    final open = _open.remove(conversation);
    if (open == null) return;
    open.timer?.cancel();
    if (why.isNotEmpty) {
      final address = open.page.address;
      _farewells.remove(conversation);
      _farewells[conversation] = address == null
          ? why
          : '$why It was ${shownAddress(address)}.';
      if (_farewells.length > 50) _farewells.remove(_farewells.keys.first);
    }
    try {
      await open.page.close();
    } on Exception catch (error) {
      _log.info('A page could not be closed: ${error.runtimeType}');
    }
    await _rest();
  }

  /// Without a page nothing listens and no port is open.
  Future<void> _rest() async {
    if (_open.isNotEmpty || _isOpening) return;
    final gate = _gate;
    _gate = null;
    final isSilent = _warnings?.cancel();
    _warnings = null;
    await isSilent;
    await gate?.close();
  }

  Future<void> close() => _opening.run(() async {
    for (final conversation in _open.keys.toList()) {
      await _close(conversation, 'The app was closed.');
    }
  });
}

final class _OpenPage {
  _OpenPage(this.page);

  final BrowserPage page;
  Timer? timer;
}
