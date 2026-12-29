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

/// What was saved: the hosts, those of them of which there are only cookies, and
/// what the name had before and still has.
typedef KeptSignIns = ({
  List<String> sites,
  List<String> silent,
  List<String> others,
});

/// What became of saved sign-ins that were loaded.
typedef LoadedSignIns = ({
  List<String> sites,

  /// Of these all is over.
  List<String> ended,

  /// Of these only cookies were saved.
  List<String> silent,

  /// How many cookies the system did not take.
  int refused,
});

/// What `localStorage` of a site gets from the first document of the site, whose
/// [script] asks the [question].
typedef _Waiting = ({
  String question,
  String script,
  Map<String, String> items,
});

/// Puts what sites know the user by aside, and back.
///
/// It is done for all pages of the phone, which share one store, so one at a
/// time.
final class SignInKeeper {
  SignInKeeper(this._views) {
    _endings = _views.endings.listen((_) {
      _round++;
      _waiting.clear();
    });
  }

  final WebViews _views;
  final Mutex _mutex = Mutex();
  late final StreamSubscription<void> _endings;

  /// Changes when the user signs out of all websites. What was begun before
  /// must not bring anything back.
  int _round = 0;

  /// By site, for all conversations.
  final Map<String, _Waiting> _waiting = {};

  /// Those that are open, whichever conversation they belong to.
  final Set<BrowserPage> _pages = {};

  /// How our questions begin. No page can know it: a script of ours has asked
  /// before those of the page run.
  final String _sign = _random();
  int _next = 0;

  static const PhoneToolError _isOver = PhoneToolError(
    'The user has signed out of all websites meanwhile.',
    wasExecuted: true,
  );

  /// From now on [page] can get what waits for sites.
  Future<void> join(BrowserPage page) {
    _pages.add(page);
    return page.awaitSites(_scripts);
  }

  void leave(BrowserPage page) => _pages.remove(page);

  List<String> _scripts() => [for (final it in _waiting.values) it.script];

  /// What a page of the phone gets to hear when it asks [question]. Null for one
  /// that is not ours.
  ///
  /// Only the first document of a site may go ahead, wherever it is. The others
  /// may still have the script, but what the user or the site has written since
  /// must stay.
  String? answer(String question) {
    if (!question.startsWith(_sign)) return null;
    for (final MapEntry(key: site, :value) in _waiting.entries) {
      if (value.question != question) continue;
      _waiting.remove(site);
      unawaited(_tellPages());
      return goAhead;
    }
    return '';
  }

  /// Gives every page what waits now, and takes away what does not any more.
  Future<void> _tellPages() => Future.wait([
    for (final page in _pages.toList())
      if (!page.isGone)
        page.awaitSites(_scripts).onError<Exception>((error, _) {
          // It was closed meanwhile.
          _log.info('A page does not wait for sites: ${error.runtimeType}');
        }),
  ]);

  /// Saves what the sites of [memory] keep under [name], and says which ones
  /// had something. What the name has of other sites stays. [pages] are those
  /// that are open. Saves nothing when there is nothing.
  Future<KeptSignIns> save(
    String name, {
    required SiteMemory memory,
    required Iterable<BrowserPage> pages,
  }) async {
    final round = _round;
    final storage = <String, Map<String, String>>{};
    for (final page in pages) {
      await page.alone(() async {
        final site = originOf(page.address);
        if (page.isGone || site == null) return;
        try {
          final kept = await page.keptStorage();
          if (kept != null) storage[kept.origin] = kept.items;
        } on Exception catch (error) {
          _log.info('The storage of a page was not read: ${error.runtimeType}');
        }
      });
    }
    return _mutex.run(() async {
      final sites = [
        for (final site in memory.sites)
          SiteSignIn(
            site,
            cookies: await _cookiesOf(memory.addressesOf(site)),
            // The cookies are there already, and this belongs to them. What an
            // open page still has is older.
            storage: _waiting[site]?.items ?? storage[site],
          ),
      ]..removeWhere((it) => it.cookies.isEmpty && (it.storage ?? {}).isEmpty);
      if (sites.isEmpty) {
        return (
          sites: const <String>[],
          silent: const <String>[],
          others: const <String>[],
        );
      }
      final replaced = {for (final site in sites) site.origin};
      final others = [
        for (final site in await _savedAs(name))
          if (!replaced.contains(site.origin)) site,
      ];
      if (round != _round) throw _isOver;
      await _views.signIns.save(name, SignIns([...sites, ...others]));
      return (
        sites: [for (final site in sites) site.host],
        silent: [
          for (final site in sites)
            if (site.storage == null) site.host,
        ],
        others: [for (final site in others) site.host],
      );
    });
  }

  /// Nothing for a name that is new or cannot be read any more. When it merely
  /// cannot be read now, that is thrown: it must not be written over.
  Future<List<SiteSignIn>> _savedAs(String name) async {
    final all = await _views.signIns.all();
    return all.any((it) => it.name == name && it.isReadable)
        ? (await _views.signIns.read(name))?.sites ?? const []
        : const [];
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
  /// now. What goes into `localStorage` waits until a page of the phone opens
  /// the site. Null when nothing has this name.
  Future<LoadedSignIns?> load(
    String name, {
    required SiteMemory memory,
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
      if (round != _round) throw _isOver;
      _await(saved);
      return (saved: saved, refused: refused);
    });
    if (saved == null) return null;
    await _tellPages();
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
      silent: [
        for (final site in saved.sites)
          if (site.storage == null && !ended.contains(site.host)) site.host,
      ],
      refused: refused,
    );
  }

  /// Takes the place of what waited for the same sites.
  void _await(SignIns saved) {
    for (final site in saved.sites) {
      _waiting.remove(site.origin);
      if (site.storage case final items?) {
        final question = '$_sign${_next++}';
        _waiting[site.origin] = (
          question: question,
          script: puttingBack(site.origin, items, question: question),
          items: items,
        );
      }
    }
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

  static String _random() {
    final random = Random.secure();
    return base64UrlEncode([for (var i = 0; i < 12; i++) random.nextInt(256)]);
  }

  Future<void> close() => _endings.cancel();
}
