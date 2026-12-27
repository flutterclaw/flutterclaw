import 'dart:async';

import 'package:fc_core/fc_core.dart';

import '../../phone/phone_error.dart';
import '../../phone/pictures.dart';
import '../../phone/web_view.dart';
import '../support/output.dart';
import '../support/secrets.dart';
import '../support/tool_error.dart';
import 'page_facts.dart';
import 'page_outline.dart';
import 'page_script.g.dart';
import 'web_addresses.dart';

/// The element is not on the page any more.
final class StaleReference implements Exception {
  const StaleReference(this.ref);

  final String ref;
}

/// One page and what the model has seen of it.
final class BrowserPage {
  BrowserPage(this._view, this._addresses) {
    _news = _view.news.listen((news) {
      if (news.kind == WebNewsKind.crashed) _isGone = true;
      final others = _heard.where((other) => other.kind == news.kind);
      if (others.length < _mostOfAKind) _heard.add(news);
    }, onError: (Object _) {});
  }

  /// A page can lose a hundred advertisements in a network that blocks them,
  /// and ask something afterwards.
  static const int _mostOfAKind = 10;

  final WebView _view;
  final WebAddresses _addresses;
  late final StreamSubscription<WebNews> _news;
  final List<WebNews> _heard = [];
  final Mutex _mutex = Mutex();
  int _nextRef = 1;
  bool _isGone = false;

  /// What the model saw last from the top of the page, and where.
  ({Uri? address, PageOutline outline})? _seen;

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
    await _view.close();
  }

  /// Opens [address] and throws what keeps it from being there.
  Future<void> go(Uri address, CancelToken cancel) async {
    if (await _addresses.refusalOf(address) case final refusal?) {
      throw PhoneToolError(refusal);
    }
    cancel.throwIfCancelled();
    _heard.clear();
    await _view.go(address, cancel: cancel);
    await _view.settled();
    final isRefused = _heard.any(
      (news) =>
          news.kind == WebNewsKind.refused &&
          (news.address == address || _view.address == null),
    );
    if (isRefused) throw const PhoneToolError(_refused);
    await _checkAddress();
  }

  Future<bool> back() async {
    _heard.clear();
    final went = await _view.back();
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
          'args': {...args, 'next': _nextRef},
        },
      ),
    );
    if (answer == null) {
      throw const PhoneFailed('The page could not be read. Try again.');
    }
    final next = answer.integer('next') ?? 0;
    if (next > _nextRef && next < _nextRef + 1000000) _nextRef = next;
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
    _heard.clear();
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
  Future<PhoneFile> picture() async {
    await _ask('veil');
    try {
      return await _view.picture();
    } finally {
      // If the page has gone meanwhile, the dots have gone with it.
      await _ask('unveil').then((_) {}, onError: (Object _) {});
    }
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

  static const int _linesPerRead = 3000;

  Future<({JsonMap answer, PageOutline outline})> _read(JsonMap args) async {
    final answer = args.str('ref') == null
        ? await _ask('snapshot', args)
        : await _askAbout(args.requireStr('ref'), 'snapshot', args);
    final text = withoutCardNumbers(answer.str('text') ?? '');
    return (
      answer: answer,
      outline: PageOutline(
        text.length > 2000000 ? text.substring(0, 2000000) : text,
        goesOn: answer.flag('isCut'),
      ),
    );
  }

  String _head(JsonMap answer) {
    final title = oneLineOf(answer.str('title') ?? '', 200);
    final names = [
      if (title.isNotEmpty) '"$title"',
      if (address case final address?) shownAddress(address),
    ];
    final lines = [
      'Page: ${names.join(' ')}',
      if (answer.flag('isLoading')) 'It is still loading.',
      if (answer.flag('isModal'))
        'A dialog is open. The rest of the page is behind it.',
    ];
    return lines.join('\n');
  }

  /// The page as an outline.
  Future<String> outline({String? ref, int offset = 0}) async {
    final (:answer, :outline) = await _read({
      'ref': ?ref,
      'most': offset + _linesPerRead,
    });
    if (ref == null) _seen = (address: address, outline: outline);
    final more = ref == null ? '' : 'ref $ref and ';
    return [
      _head(answer),
      ..._tidings(),
      outline.part(offset: offset, more: more),
    ].join('\n');
  }

  /// What changed since the model looked last, or the page when that is shorter
  /// or when it is another one.
  Future<String> changes() async {
    final before = _seen;
    final (:answer, :outline) = await _read({'most': _linesPerRead});
    _seen = (address: address, outline: outline);
    final tidings = _tidings();
    final isSamePage =
        before?.address?.removeFragment() == address?.removeFragment();
    final changes = isSamePage ? outline.changesSince(before!.outline) : null;
    return [
      if (changes == null) _head(answer),
      ...tidings,
      if (changes == null)
        outline.part()
      else if (changes.isEmpty)
        'Nothing on the page changed so far. Look again in a moment. Some '
            'pages only react to the user: browser_ask_user.'
      else ...[
        'What changed on the page:',
        changes,
      ],
    ].join('\n');
  }

  /// What is in the visible part.
  Future<String> visible() async {
    final (answer: _, :outline) = await _read({
      'most': _linesPerRead,
      'inView': true,
    });
    return [..._tidings(), outline.part()].join('\n');
  }

  /// The text of the page for reading.
  Future<String> article({String? ref, int offset = 0}) async {
    final answer = ref == null
        ? await _ask('article')
        : await _askAbout(ref, 'article');
    final more = 'view text and ${ref == null ? '' : 'ref $ref and '}';
    return [
      _head(answer),
      '',
      PageOutline(withoutCardNumbers(answer.str('text') ?? ''))
          .part(offset: offset, more: more),
    ].join('\n');
  }

  /// What happened besides, in our words. Texts of the page are in quotes.
  List<String> _tidings() {
    final heard = _heard.toList();
    _heard.clear();
    final refused = {
      for (final news in heard)
        if (news.kind == WebNewsKind.refused) ?news.address?.host,
    };
    return [
      for (final news in heard)
        ...switch (news.kind) {
          WebNewsKind.dialog => [
            'The page asked "${oneLineOf(news.text, 300)}" and was answered '
                'with Cancel.',
          ],
          WebNewsKind.download => [
            'The page wanted to download "${oneLineOf(news.text, 100)}". '
                'Files are not downloaded here.',
          ],
          WebNewsKind.window => [
            'The page wanted to open a new window'
                '${news.address == null ? '' : ' with ${shownAddress(news.address!)}'}. '
                'Open it with browser_navigate if it is needed.',
          ],
          WebNewsKind.refused || WebNewsKind.crashed => const <String>[],
        },
      if (refused.isNotEmpty)
        'Parts of the page from ${refused.take(5).join(', ')} were not loaded.',
    ];
  }
}

/// [address] for a model, without the tokens that a login leaves in it.
String shownAddress(Uri address) => oneLineOf(redactSecrets('$address'), 300);

/// `site.com`, or `site.com:8080` where the port is not the usual one.
String hostAndPort(Uri address) =>
    address.hasPort && address.port != (address.scheme == 'https' ? 443 : 80)
    ? '${address.host}:${address.port}'
    : address.host;
