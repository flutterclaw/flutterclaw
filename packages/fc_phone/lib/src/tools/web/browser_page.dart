import 'dart:async';
import 'dart:math';

import 'package:fc_core/fc_core.dart';

import '../../phone/phone_error.dart';
import '../../phone/pictures.dart';
import '../../phone/sign_ins.dart';
import '../../phone/web_view.dart';
import '../support/output.dart';
import '../support/secrets.dart';
import '../support/tool_error.dart';
import 'page_code.dart';
import 'page_facts.dart';
import 'page_judge.dart';
import 'page_key.dart';
import 'page_outline.dart';
import 'page_script.g.dart';
import 'page_sites.dart';
import 'site_memory.dart';
import 'web_addresses.dart';

part 'browser_page_control.dart';
part 'browser_page_reading.dart';

/// The element is not on the page any more.
final class StaleReference implements Exception {
  const StaleReference(this.ref);

  final String ref;
}

/// Numbers for the elements of all pages of a conversation, so that a reference
/// of one page never means something on another.
final class PageRefs {
  int _next = 1;
}

/// What a site keeps in `localStorage`, and which one it is.
typedef KeptStorage = ({String origin, Map<String, String> items});

/// One page and what the model has seen of it.
final class BrowserPage {
  BrowserPage(this._view, this._addresses, this._refs, {SiteMemory? memory})
    : normalAgent = _view.userAgent {
    _visits = _view.visits.listen(memory?.visit, onError: (Object _) {});
    _news = _view.news.listen((news) {
      if (news.kind == WebNewsKind.crashed) _isGone = true;
      if (news.kind == WebNewsKind.download) {
        _offer = switch (news.address) {
          final address? => (address: address, name: news.text),
          null => null,
        };
      }
      final others = _heard.where((other) => other.kind == news.kind);
      if (others.length < _mostOfAKind) _heard.add(news);
    }, onError: (Object _) {});
  }

  /// A page can lose a hundred advertisements in a network that blocks them,
  /// and ask something afterwards.
  static const int _mostOfAKind = 10;

  final WebView _view;
  final WebAddresses _addresses;
  final PageRefs _refs;

  /// What the normal browser of the phone says that it is.
  final String normalAgent;
  late final StreamSubscription<WebNews> _news;
  late final StreamSubscription<Uri> _visits;
  final List<WebNews> _heard = [];
  final Mutex _mutex = Mutex();
  ({Uri address, String name})? _offer;
  PageDress _dress = const PageDress();

  /// The site that got a user agent somebody made up.
  String? _dressedFor;

  /// What runs when a document is opened, by what the user has allowed.
  Map<String, String> _starts = const {};

  /// The scripts of what waits for sites.
  List<String> _waiting = const [];
  final Mutex _starting = Mutex();
  bool _isGone = false;

  /// What the model saw last from the top of the page, and where.
  ({Uri? address, PageOutline outline})? _seen;

  /// The file that the page has offered last, since it was opened or tapped.
  ({Uri address, String name})? get offer => _offer;

  /// What the browser says to sites that it is.
  String get userAgent => _view.userAgent;

  Uri? get address => _view.address;
  String get host => address == null ? '' : hostAndPort(address!);
  bool get isBusy => _mutex.isBusy;

  /// The system took the page away.
  bool get isGone => _isGone;

  /// Calls for the same page wait for each other.
  Future<T> alone<T>(Future<T> Function() work) => _mutex.run(work);

  Future<void> close() async {
    _isGone = true;
    await _news.cancel();
    await _visits.cancel();
    await _view.close();
  }

  /// Opens [address] and throws what keeps it from being there.
  ///
  /// A file at an address that [isNamed] by the agent itself is no offer of a
  /// page: it would be got in the name of the user.
  Future<void> go(
    Uri address,
    CancelToken cancel, {
    bool isNamed = false,
  }) async {
    if (await _addresses.refusalOf(address) case final refusal?) {
      throw PhoneToolError(refusal);
    }
    cancel.throwIfCancelled();
    // It was made for one site and says nothing to others.
    if (_dressedFor case final host? when host != address.host) {
      await dress(_dress.asNormal);
    }
    _forget();
    final before = _view.address;
    await _view.go(address, cancel: cancel);
    await _view.settled();
    // A file leaves the page that was open.
    if (isNamed &&
        (_view.address == before ||
            _offer?.address == address ||
            _offer?.address == _view.address)) {
      _offer = null;
    }
    final isRefused = _heard.any(
      (news) =>
          news.kind == WebNewsKind.refused &&
          (news.address == address || _view.address == null),
    );
    if (isRefused) throw const PhoneToolError(_refused);
    await _checkAddress();
  }

  /// What the page did before says nothing about what comes now.
  void _forget() {
    _heard.clear();
    _offer = null;
  }

  Future<bool> back() => _move(_view.back);

  Future<bool> forward() => _move(_view.forward);

  Future<bool> _move(Future<bool> Function() move) async {
    _forget();
    final went = await move();
    if (went) await _view.settled();
    return went;
  }

  static const String _refused =
      'The page leads to an address that may not be opened: only public '
      'servers are allowed.';

  /// The system view was told what it may load. This looks at the result as
  /// well, before anything of it is read or touched.
  Future<void> _checkAddress() async {
    if (_isGone) throw const PhoneFailed('The page was closed by the system.');
    final address = _view.address;
    if (address == null) {
      throw const PhoneToolError(
        'No page is open. Open one with browser_navigate.',
      );
    }
    if (await _addresses.refusalOf(address) != null) {
      await _view.go(Uri.parse('about:blank'));
      _seen = null;
      throw const PhoneToolError(_refused, wasExecuted: true);
    }
  }

  Future<JsonMap> _ask(String op, [JsonMap args = const {}]) async {
    await _checkAddress();
    final answer = asJsonMap(
      await _view.run(
        pageScript,
        arguments: {
          'op': op,
          'args': {...args, 'next': _refs._next},
        },
      ),
    );
    if (answer == null) {
      throw const PhoneFailed('The page could not be read. Try again.');
    }
    final next = answer.integer('next') ?? 0;
    if (next > _refs._next && next < _refs._next + 1000000) {
      _refs._next = next;
    }
    return answer;
  }

  Future<JsonMap> _askAbout(
    String ref,
    String op, [
    JsonMap args = const {},
  ]) async {
    final answer = await _ask(op, {...args, 'ref': ref});
    if (answer.flag('stale')) throw StaleReference(ref);
    return answer;
  }

  Future<PageFacts> look(String ref) async =>
      PageFacts(await _askAbout(ref, 'look'));

  /// Touches the element, if a finger could.
  Future<void> tap(String ref, CancelToken cancel) async {
    final aim = await _askAbout(ref, 'aim');
    final x = aim.number('x');
    final y = aim.number('y');
    if (x == null || y == null) {
      final cover = oneLineOf(aim.str('cover') ?? '', 80);
      final coverRef = oneLineOf(aim.str('coverRef') ?? '', 12);
      throw PhoneToolError(
        aim.flag('isHidden') || cover.isEmpty
            ? '$ref cannot be seen. It may be in something that is closed.'
            : '$ref is covered by "$cover" ($coverRef). Close '
                  'that first.',
      );
    }
    cancel.throwIfCancelled();
    _forget();
    await _view.tap(x, y);
    await _view.settled();
    // After a change of page there is nothing left to release.
    final hit = await _ask('release');
    if (hit.str('hit') == 'no') {
      throw PhoneToolError('$ref moved away before it was tapped. Try again.');
    }
  }

  /// Puts [text] into a field or chooses an option, and returns what the field
  /// holds now.
  Future<String> fill(String ref, String text) =>
      _change(ref, 'fill', {'text': text});

  Future<String> giveFile(
    String ref, {
    required String name,
    required String type,
    required String data,
  }) => _change(ref, 'file', {'name': name, 'type': type, 'data': data});

  Future<String> _change(String ref, String op, JsonMap args) async {
    _heard.clear();
    final answer = await _askAbout(ref, op, args);
    if (answer.str('problem') case final problem?) {
      throw PhoneToolError('$ref: ${oneLineOf(problem, 1500)}');
    }
    return answer.str('value') ?? '';
  }

  /// Presses Enter in a field.
  Future<void> enter(String ref, CancelToken cancel) async {
    cancel.throwIfCancelled();
    await _askAbout(ref, 'submit');
    await _view.settled();
  }

  Future<void> settled() => _view.settled();

  /// How far it moved and how much of the page lies above the lower edge.
  Future<({int moved, int percent})> scroll(
    String direction,
    String? ref,
  ) async {
    _heard.clear();
    final args = {'direction': direction};
    final answer = ref == null
        ? await _ask('scroll', args)
        : await _askAbout(ref, 'scroll', args);
    await _view.settled();
    return (
      moved: answer.integer('moved') ?? 0,
      percent: (answer.integer('percent') ?? 100).clamp(0, 100),
    );
  }

  /// The visible part, with dots over passwords, codes and card numbers.
  /// Of [ref], only the part that belongs to it.
  Future<PhoneFile> picture({String? ref}) async {
    final part = ref == null ? null : await _partOf(ref);
    await _ask('veil');
    try {
      return await _view.picture(part: part);
    } finally {
      // If the page has gone meanwhile, the dots have gone with it.
      await _ask('unveil').then((_) {}, onError: (Object _) {});
    }
  }

  Future<PagePart> _partOf(String ref) async {
    final place = await _askAbout(ref, 'place');
    if ((
          place.number('left'),
          place.number('top'),
          place.number('width'),
          place.number('height'),
        )
        case (final left?, final top?, final width?, final height?)
        when width >= 1 && height >= 1 && left >= 0 && top >= 0) {
      return (
        left: left.toDouble(),
        top: top.toDouble(),
        width: width.toDouble(),
        height: height.toDouble(),
      );
    }
    throw PhoneToolError('$ref cannot be seen.');
  }

  Future<bool> letUserContinue({
    required String askedBy,
    required String reason,
    required CancelToken cancel,
  }) async {
    await _checkAddress();
    _heard.clear();
    final isDone = await _view.letUserContinue(
      askedBy: askedBy,
      reason: reason,
      cancel: cancel,
    );
    if (isDone) await _view.settled();
    return isDone;
  }
}
