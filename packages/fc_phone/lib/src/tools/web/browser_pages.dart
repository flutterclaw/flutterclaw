import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../../phone/web_view.dart';
import '../support/output.dart';
import '../support/tool_error.dart';
import 'browser_page.dart';
import 'page_sites.dart';
import 'page_tabs.dart';
import 'sign_in_keeper.dart';
import 'site_memory.dart';
import 'web_addresses.dart';
import 'web_gate.dart';

final Logger _log = Logger('fc.phone.web');

/// The open pages, by the conversations they belong to.
///
/// Pages take a lot of memory. Those of a conversation are closed when nobody
/// used them for a while, when the system runs short, and when another
/// conversation needs the place.
final class BrowserPages {
  BrowserPages(this._addresses, {this._idle = const Duration(minutes: 10)});

  /// Conversations with pages, tabs of one of them, and pages in all.
  static const int _most = 3;
  static const int mostTabs = 5;
  static const int _mostPages = 8;

  final WebAddresses _addresses;
  final Duration _idle;

  /// The least recently used first.
  final Map<String, PageTabs> _open = {};

  /// Why a conversation has no page any more, for the next call.
  final Map<String, String> _farewells = {};

  /// Where the conversations have been, the least recently used first.
  final Map<String, SiteMemory> _memories = {};
  SignInKeeper? _keeper;
  final Mutex _opening = Mutex();

  /// Whether a page is being made, which needs the gate as much as an open one.
  bool _isOpening = false;
  WebGate? _gate;
  StreamSubscription<void>? _warnings;

  /// How many pages are open.
  int get length =>
      _open.values.fold(0, (count, tabs) => count + tabs.all.length);

  /// The host of the page of [conversation], for somebody who only asks. Null
  /// when it has none.
  String? hostOf(String conversation) =>
      switch (_open[conversation]?.current.page) {
        final page? when !page.isGone => present(page.host),
        _ => null,
      };

  /// The tabs of [conversation]. Throws when it has none.
  PageTabs tabsOf(String conversation) {
    of(conversation);
    return _open[conversation]!;
  }

  /// The current page of [conversation]. Throws when it has none.
  BrowserPage of(String conversation) {
    final tabs = _open.remove(conversation);
    if (tabs != null) {
      _open[conversation] = tabs;
      if (!tabs.current.page.isGone) {
        _wait(conversation, tabs);
        return tabs.current.page;
      }
      if (tabs.all.length > 1) {
        final gone = tabs.current;
        unawaited(closeTab(conversation, gone));
        throw PhoneToolError(
          'The system closed tab ${gone.number}. The current one is tab '
          '${tabs.current.number} now: look at it with browser_snapshot.',
        );
      }
      unawaited(_close(conversation, 'The system closed the page.'));
    }
    final farewell = _farewells[conversation];
    throw PhoneToolError(
      '${farewell ?? 'No page is open.'} Open one with browser_navigate.',
      // It holds the last address, which the page could choose.
      wasExecuted: farewell != null,
    );
  }

  /// Where [conversation] has been. It is remembered after its pages are closed.
  SiteMemory memoryOf(String conversation) {
    final memory = _memories.remove(conversation) ?? SiteMemory();
    _memories[conversation] = memory;
    if (_memories.length > 50) _memories.remove(_memories.keys.first);
    return memory;
  }

  /// All open pages of [conversation].
  List<BrowserPage> pagesOf(String conversation) => [
    for (final tab in _open[conversation]?.all ?? const <PageTab>[]) tab.page,
  ];

  SignInKeeper keeperFor(WebViews views) => _keeper ??= SignInKeeper(views);

  /// Tells where the pages of [conversation] have arrived. [page] is the one
  /// that somebody has just worked with.
  Future<void> arrived(String conversation, BrowserPage page) async {
    final memory = _memories[conversation];
    if (memory == null || memory.waiting.isEmpty) return;
    final pages = pagesOf(conversation);
    await SignInKeeper.arrived(page, memory: memory, pages: pages);
  }

  /// The current page of [conversation], a new one if it has none or if
  /// [isNew].
  Future<BrowserPage> openFor(
    String conversation, {
    required WebViews views,
    bool isNew = false,
  }) => _opening.run(() async {
    var tabs = _open[conversation];
    if (tabs != null && tabs.all.every((tab) => tab.page.isGone)) {
      await _close(conversation, '');
      tabs = null;
    }
    if (tabs != null && !isNew) return of(conversation);
    if (tabs != null && tabs.all.length >= mostTabs) {
      throw const PhoneToolError(
        '$mostTabs tabs are open, and there cannot be more. Close one with '
        'browser_tabs.',
      );
    }
    await _makeRoomFor(conversation);
    final refs = tabs?.refs ?? PageRefs();
    final BrowserPage page;
    _isOpening = true;
    try {
      page = await _make(
        refs,
        views,
        memory: memoryOf(conversation),
        like: tabs?.current.page,
      );
    } on Object {
      _isOpening = false;
      await _rest();
      rethrow;
    }
    _isOpening = false;
    _farewells.remove(conversation);
    // The others can have been closed meanwhile.
    final open = _open[conversation] ??= PageTabs(refs);
    open.add(page);
    _wait(conversation, open);
    return page;
  });

  Future<void> _makeRoomFor(String conversation) async {
    while (true) {
      final others = _open.entries.where((it) => it.key != conversation);
      if (others.isEmpty || others.length < _most && length < _mostPages) {
        return;
      }
      final idle = others.where((entry) => !entry.value.isBusy);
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
  }

  /// A page that is set up as the one before was for the same task, [like].
  Future<BrowserPage> _make(
    PageRefs refs,
    WebViews views, {
    required SiteMemory memory,
    BrowserPage? like,
  }) async {
    final gate = _gate ??= await WebGate.open(_addresses);
    _warnings ??= views.memoryWarnings.listen((_) => _saveMemory());
    final page = BrowserPage(
      await views.open(
        allows: _addresses.allows,
        proxy: gate.address,
        homeHosts: _addresses.allowedHosts,
      ),
      _addresses,
      refs,
      memory: memory,
    );
    try {
      if (like != null && like.worn != const PageDress()) {
        await page.dressLike(like);
      }
      await page.awaitSites(memory.waiting);
      return page;
    } on Object {
      await _end(page);
      rethrow;
    }
  }

  /// Closes [tab], and with the last one everything of the conversation.
  Future<void> closeTab(String conversation, PageTab tab) async {
    final tabs = _open[conversation];
    if (tabs == null || !tabs.all.contains(tab)) return;
    if (tabs.all.length == 1) return _close(conversation, '');
    tabs.remove(tab);
    await _end(tab.page);
  }

  /// Closes the tab of [page] if it is still there, and goes [backTo] another.
  Future<void> closePage(
    String conversation,
    BrowserPage page, {
    PageTab? backTo,
  }) async {
    final tabs = _open[conversation];
    final tab = tabs?.all.where((tab) => tab.page == page).firstOrNull;
    if (tabs == null || tab == null) return;
    await closeTab(conversation, tab);
    if (backTo != null && tabs.all.contains(backTo)) tabs.current = backTo;
  }

  void _wait(String conversation, PageTabs tabs) {
    tabs.timer?.cancel();
    tabs.timer = Timer(_idle, () {
      if (tabs.isBusy) {
        _wait(conversation, tabs);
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
      if (value.isBusy) continue;
      unawaited(
        _close(key, 'The page was closed because the phone ran out of memory.'),
      );
    }
  }

  Future<void> _close(String conversation, String why) async {
    final tabs = _open.remove(conversation);
    if (tabs == null) return;
    tabs.timer?.cancel();
    if (why.isNotEmpty) {
      final address = tabs.current.page.address;
      _farewells.remove(conversation);
      _farewells[conversation] = address == null
          ? why
          : '$why It was ${shownAddress(address)}.';
      if (_farewells.length > 50) _farewells.remove(_farewells.keys.first);
    }
    await Future.wait([for (final tab in tabs.all) _end(tab.page)]);
    await _rest();
  }

  static Future<void> _end(BrowserPage page) async {
    try {
      await page.close();
    } on Exception catch (error) {
      _log.info('A page could not be closed: ${error.runtimeType}');
    }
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
    await _keeper?.close();
  });
}
