import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../../phone/phone_error.dart';
import '../../phone/sign_ins.dart';
import '../../phone/web_view.dart';
import '../support/tool_error.dart';
import 'browser_page.dart';
import 'page_code.dart';
import 'site_memory.dart';

final Logger _log = Logger('fc.phone.web');

/// What was saved: the hosts, and those whose page did not tell what it keeps.
typedef KeptSignIns = ({List<String> sites, List<String> silent});

/// What became of saved sign-ins that were loaded.
typedef LoadedSignIns = ({
  List<String> sites,

  /// Of these all is over.
  List<String> ended,

  /// How many cookies the system did not take.
  int refused,
});

/// Puts what sites know the user by aside, and back.
///
/// It is done for all pages of the phone, which share one store, so one at a
/// time.
final class SignInKeeper {
  SignInKeeper(this._views) {
    _endings = _views.endings.listen((_) {
      _round++;
      for (final memory in _waitingIn) {
        memory.waiting.clear();
      }
      _waitingIn.clear();
    });
  }

  final WebViews _views;
  final Mutex _mutex = Mutex();
  late final StreamSubscription<void> _endings;

  /// Changes when the user signs out of all websites. What was begun before
  /// must not bring anything back.
  int _round = 0;
  final Set<SiteMemory> _waitingIn = {};

  static const PhoneToolError _isOver = PhoneToolError(
    'The user has signed out of all websites meanwhile.',
    wasExecuted: true,
  );

  /// Saves what the sites of [memory] keep under [name], and says which ones
  /// had something. [pages] are those that are open. Saves nothing when there is
  /// nothing.
  Future<KeptSignIns> save(
    String name, {
    required SiteMemory memory,
    required Iterable<BrowserPage> pages,
  }) async {
    final round = _round;
    final storage = <String, Map<String, String>>{};
    final silent = <String>{};
    for (final page in pages) {
      await page.alone(() async {
        final site = originOf(page.address);
        if (page.isGone || site == null) return;
        try {
          final kept = await page.keptStorage();
          if (kept != null) storage[kept.origin] = kept.items;
        } on Exception catch (error) {
          _log.info('The storage of a page was not read: ${error.runtimeType}');
          silent.add(site);
        }
      });
    }
    return _mutex.run(() async {
      final sites = [
        for (final site in memory.sites)
          SiteSignIn(
            site,
            cookies: await _cookiesOf(memory.addressesOf(site)),
            storage: storage[site],
          ),
      ].where((it) => it.cookies.isNotEmpty || (it.storage ?? {}).isNotEmpty);
      if (sites.isEmpty) {
        return (sites: const <String>[], silent: const <String>[]);
      }
      if (round != _round) throw _isOver;
      await _views.signIns.save(name, SignIns([...sites]));
      return (
        sites: [for (final site in sites) site.host],
        silent: [
          for (final site in sites)
            if (silent.contains(site.origin) && site.storage == null) site.host,
        ],
      );
    });
  }

  Future<List<WebCookie>> _cookiesOf(Set<Uri> addresses) async {
    final found = <(String, String?, String), WebCookie>{};
    for (final address in addresses) {
      for (final it in await _views.cookies.of(address)) {
        // One without a name cannot be put back.
        if (it.name.isNotEmpty) found[(it.name, it.domain, it.path)] = it;
      }
    }
    return found.values.toList();
  }

  /// Puts back what is saved under [name], in place of what these sites know
  /// now. What goes into `localStorage` waits in [memory] and in [pages] until
  /// the site is opened. Null when nothing has this name.
  Future<LoadedSignIns?> load(
    String name, {
    required SiteMemory memory,
    required Iterable<BrowserPage> pages,
    required DateTime now,
  }) async {
    final round = _round;
    bool isValid(WebCookie it) => it.expires?.isAfter(now) ?? true;
    final (:saved, :refused) = await _mutex.run(() async {
      final saved = await _views.signIns.read(name);
      if (saved == null) return (saved: null, refused: 0);
      final refused = await _replaceCookies(
        saved,
        memory,
        isValid: isValid,
        isOver: () => round != _round,
      );
      return (saved: saved, refused: refused);
    });
    if (saved == null) return null;
    if (round != _round) throw _isOver;
    for (final site in saved.sites) {
      final items = site.storage;
      if (items == null) {
        memory.waiting.remove(site.origin);
      } else {
        final mark = _newMark();
        memory.waiting[site.origin] = (
          mark: mark,
          script: puttingBack(site.origin, items, mark: mark),
        );
      }
    }
    _waitingIn
      ..removeWhere((it) => it.waiting.isEmpty)
      ..add(memory);
    for (final page in pages) {
      await page.alone(() => _await(page, memory));
    }
    final ended = {
      for (final site in saved.sites)
        if (!site.cookies.any(isValid) && (site.storage ?? {}).isEmpty)
          site.host,
    };
    return (
      sites: [
        for (final site in saved.sites)
          if (!ended.contains(site.host)) site.host,
      ],
      ended: [...ended],
      refused: refused,
    );
  }

  /// Returns how many the system did not take.
  Future<int> _replaceCookies(
    SignIns saved,
    SiteMemory memory, {
    required bool Function(WebCookie cookie) isValid,
    required bool Function() isOver,
  }) async {
    final cookies = _views.cookies;
    var refused = 0;
    try {
      // For all sites first: they share cookies of the domain above them.
      for (final site in saved.sites) {
        final paths = [for (final it in site.cookies) it.path];
        for (final address in memory.addressesOf(site.origin, paths)) {
          for (final it in await cookies.of(address)) {
            if (isOver()) throw _isOver;
            await cookies.delete(address, it);
          }
        }
      }
      for (final site in saved.sites) {
        for (final it in site.cookies.where(isValid)) {
          if (isOver()) throw _isOver;
          final address = Uri.parse(site.origin).replace(path: '/');
          if (!await cookies.set(address, it)) refused++;
        }
      }
    } on PhoneFailed {
      throw const PhoneToolError(
        'The browser stopped in the middle, so these sign-ins are there only in '
        'part. Load them again.',
        wasExecuted: true,
      );
    }
    return refused;
  }

  /// Looks whether the site of [page] has got what waited for it, and lets it
  /// wait nowhere any more: what the site has written since must stay. To be
  /// called by whoever has the [page] alone; [pages] are all of the conversation.
  static Future<void> arrived(
    BrowserPage page, {
    required SiteMemory memory,
    required Iterable<BrowserPage> pages,
  }) async {
    final site = originOf(page.address);
    final waiting = memory.waiting[site];
    if (site == null || waiting == null || page.isGone) return;
    try {
      if (!await page.hasMark(waiting.mark)) return;
      memory.waiting.remove(site);
      for (final other in pages) {
        await _await(other, memory);
      }
      await page.dropMark(waiting.mark);
    } on Exception catch (error) {
      _log.info('A site was not looked at: ${error.runtimeType}');
    }
  }

  static Future<void> _await(BrowserPage page, SiteMemory memory) async {
    if (page.isGone) return;
    try {
      await page.awaitSites(memory.waiting);
    } on PhoneFailed {
      // It was closed meanwhile.
      _log.info('A page does not wait for its site');
    }
  }

  static final Random _random = Random.secure();

  /// Sites can see it, so it does not say what it is.
  static String _newMark() =>
      base64UrlEncode([for (var i = 0; i < 12; i++) _random.nextInt(256)]);

  Future<void> close() => _endings.cancel();
}
