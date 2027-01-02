part of 'browser_page.dart';

const int _linesPerRead = 3000;

/// A text near an element: its place in the page, how far up the page both have
/// something in common, and how far it is.
typedef _Beside = ({int at, int level, int gap, String words});

/// The page as text for a model.
extension PageReading on BrowserPage {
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

  /// Title and address, for a list of pages.
  String get named {
    final title = oneLineOf(_view.title, 100);
    return [
      if (title.isNotEmpty) '"$title"',
      if (address case final address?) shownAddress(address) else '(empty)',
    ].join(' ');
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
      ...takeTidings(),
      outline.part(offset: offset, more: more),
    ].join('\n');
  }

  /// What changed since the model looked last, or the page when that is shorter
  /// or when it is another one.
  ///
  /// [hint] says what to do when nothing did.
  Future<String> changes({
    String hint = 'Some pages only react to the user: browser_ask_user.',
  }) async {
    final before = _seen;
    final (:answer, :outline) = await _read({'most': _linesPerRead});
    _seen = (address: address, outline: outline);
    final tidings = takeTidings();
    final isSamePage =
        before?.address?.removeFragment() == address?.removeFragment();
    final changes = isSamePage ? outline.changesSince(before!.outline) : null;
    return [
      if (changes == null) _head(answer),
      ...tidings,
      if (changes == null)
        outline.part()
      else if (changes.isEmpty)
        'Nothing on the page changed so far. Look again in a moment. $hint'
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
    return [...takeTidings(), outline.part()].join('\n');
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
      PageOutline(_withSafeLinks(withoutCardNumbers(answer.str('text') ?? '')))
          .part(offset: offset, more: more),
    ].join('\n');
  }

  static final RegExp _writtenLink = RegExp(
    r'(?<=\]\()https?:[^\s)]+(?=\))|(?<=<)https?:[^\s>]+(?=>)',
  );

  /// [text] with its addresses freed of keys. The words of a page stay as they
  /// are, because much that is written there only looks like one.
  static String _withSafeLinks(String text) =>
      text.replaceAllMapped(_writtenLink, (match) => redactSecrets(match[0]!));

  /// The code of the page, broken into lines at its tags.
  Future<String> html({String? ref, int offset = 0}) async {
    final answer = ref == null
        ? await _ask('html')
        : await _askAbout(ref, 'html');
    final code = redactForReading(withoutCardNumbers(answer.str('text') ?? ''));
    return _paged(
      answer,
      [for (final line in code.split('\n')) ..._broken(line)],
      ref: ref,
      view: 'html',
      offset: offset,
    );
  }

  static Iterable<String> _broken(String line) sync* {
    const most = 240;
    var from = 0;
    while (line.length - from > most) {
      final at = line.lastIndexOf('><', from + most);
      final end = at < from ? from + most : at + 1;
      yield line.substring(from, end);
      from = end;
    }
    if (line.trim().isNotEmpty) yield line.substring(from);
  }

  /// What the page and its frames have loaded.
  Future<String> requests({String? filter, int offset = 0}) async {
    final answer = await _ask('requests');
    final wanted = filter?.toLowerCase();
    final lines = [
      for (final line in (answer.str('text') ?? '').split('\n'))
        if (line.isNotEmpty &&
            (wanted == null || line.toLowerCase().contains(wanted)))
          cut(redactSecrets(line), 600)!,
    ];
    return lines.isEmpty
        ? '${_head(answer)}\n(No request${wanted == null ? '' : ' like that'}.)'
        : _paged(answer, lines, view: 'requests', offset: offset);
  }

  String _paged(
    JsonMap answer,
    List<String> lines, {
    required String view,
    required int offset,
    String? ref,
  }) => [
    _head(answer),
    '',
    PageOutline(lines.join('\n')).part(
      offset: offset,
      more: 'view $view and ${ref == null ? '' : 'ref $ref and '}',
    ),
  ].join('\n');

  /// Waits until [text] stands on the page or [ref] is on it, or with [isGone]
  /// until it is not. Returns false when that did not come within [seconds].
  Future<bool> waitFor({
    required String? text,
    required String? ref,
    required bool isGone,
    required int seconds,
    required CancelToken cancel,
  }) async {
    final wanted = text == null ? null : _plain(text);
    var left = seconds * 1000;
    var pause = 0;
    while (true) {
      cancel.throwIfCancelled();
      try {
        final now = await _ask('words', {'pause': pause, 'held': ?ref});
        final isThere = wanted == null
            ? now.flag('isThere')
            : _plain(now.str('text') ?? '').contains(wanted);
        if (isThere != isGone) {
          await _view.settled();
          return true;
        }
      } on PhoneFailed {
        // Another page came in between.
        if (_isGone) rethrow;
        await _view.settled();
      }
      if (left <= 0) return false;
      pause = min(left, 250);
      left -= pause;
    }
  }

  static String _plain(String text) =>
      text.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();

  /// What the page says around [ref], in the order of the page: the sums there,
  /// a total first of all, and the words that are nearest.
  Future<List<String>> wordsBeside(String ref) async {
    final answer = await _askAbout(ref, 'beside');
    final found = [
      for (final line in (answer.str('text') ?? '').split('\n'))
        if (_besideLine.firstMatch(line) case final parts?)
          (
            at: int.parse(parts[1]!),
            level: int.parse(parts[2]!),
            gap: int.parse(parts[3]!),
            words: withoutCardNumbers(parts[4]!),
          ),
    ]..sort((a, b) => _compare([a.level, a.gap, a.at], [b.level, b.gap, b.at]));
    final sums = [
      ...found.where((it) => namesTotal(it.words)),
      ...found.where((it) => namesSum(it.words)),
    ];
    final others = found.where((it) => !namesSum(it.words));
    // What stands there twice is said once.
    final chosen = {
      for (final (:at, level: _, gap: _, :words) in [
        ..._each(sums).take(4),
        ..._each(others).take(2),
      ])
        words: at,
    };
    return [...chosen.keys]..sort((a, b) => chosen[a]! - chosen[b]!);
  }

  static Iterable<_Beside> _each(Iterable<_Beside> found) {
    final seen = <String>{};
    return found.where((it) => seen.add(it.words));
  }

  static int _compare(List<int> one, List<int> other) {
    for (final (index, value) in one.indexed) {
      if (value != other[index]) return value - other[index];
    }
    return 0;
  }

  static final RegExp _besideLine = RegExp(
    r'^(\d{1,9}) (\d{1,6}) (\d{1,9}) (.+)$',
  );

  /// The address of a window that the page has asked for since. The news about
  /// it counts as told.
  Uri? takeWindow() {
    final at = _heard.indexWhere(
      (news) => news.kind == WebNewsKind.window && news.address != null,
    );
    return at < 0 ? null : _heard.removeAt(at).address;
  }

  /// What happened besides, in our words. Texts of the page are in quotes.
  List<String> takeTidings() {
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
            'The page offers the file "${oneLineOf(news.text, 100)}", which is '
                'not saved yet. ${fileHint(news.address, how: news.address == _offer?.address ? 'site $host and without ref' : null)}',
          ],
          WebNewsKind.window => [
            'The page wanted to open a new window'
                '${news.address == null ? '' : ' with ${shownAddress(news.address!)}'}. '
                'Open it with browser_navigate and new_tab if it is needed.',
          ],
          WebNewsKind.refused || WebNewsKind.crashed => const <String>[],
        },
      if (refused.isNotEmpty)
        'Parts of the page from ${refused.take(5).join(', ')} were not loaded.',
    ];
  }
}
