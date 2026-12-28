part of 'browser_tools.dart';

final class BrowserSnapshotTool extends BrowserTool {
  const BrowserSnapshotTool._(super._pages) : super._();

  static const List<String> _views = ['outline', 'text', 'picture'];

  @override
  ToolDescriptor get _descriptor => BrowserTool._describe(
    'browser_snapshot',
    'The open page again: its outline with references, its main text for '
        'reading, or a picture of the visible part.',
    schema({
      'view': choice(_views, 'Default outline'),
      'ref': string('Only this part, with lists in full'),
      'offset': integer('Line to go on from'),
    }),
  );

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async =>
      _looking(request, request.say('Look at the open page'));

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final args = request.arguments;
    final view = args.choice('view', _views, 'outline');
    final offset = args.integer('offset', min: 0, max: 1000000) ?? 0;
    final ref = args.text('ref', max: 40);
    final page = _page(request);
    if (view == 'picture') return _picture(request, page);
    return _on(request, page, () {
      final part = ref == null ? null : _refOf(ref);
      return view == 'text'
          ? page.article(ref: part, offset: offset)
          : page.outline(ref: part, offset: offset);
    });
  }

  Future<ToolResult> _picture(ToolRequest request, BrowserPage page) async {
    final file = await request.wait(
      page.alone(page.picture),
      discard: WorkspaceFolder.discard,
    );
    var isKept = false;
    try {
      final part = await request.media.attach(
        file.path,
        mimeType: file.mimeType,
        name: 'page.${file.mimeType == 'image/png' ? 'png' : 'jpg'}',
      );
      isKept = part.blob.path == file.path;
      return ToolResult(
        text: 'The visible part of ${page.host}.',
        media: [part],
      );
    } finally {
      if (!isKept) WorkspaceFolder.discard(file);
    }
  }
}

final class BrowserScrollTool extends BrowserTool {
  const BrowserScrollTool._(super._pages) : super._();

  static const List<String> _directions = ['down', 'up', 'top', 'bottom'];

  @override
  ToolDescriptor get _descriptor => BrowserTool._describe(
    'browser_scroll',
    'Scrolls by one screen and returns what is visible then. Only needed for '
        'pages that load more while scrolling: browser_snapshot covers the '
        'whole page.',
    schema(
      {
        'direction': choice(_directions),
        'ref': string('Scroll the list or box this is in'),
      },
      required: ['direction'],
    ),
  );

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async =>
      _looking(request, request.say('Scroll the open page'));

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final args = request.arguments;
    final direction = args.choice('direction', _directions);
    final ref = args.text('ref', max: 40);
    final page = _page(request);
    return _on(request, page, () async {
      final (:moved, :percent) = await page.scroll(
        direction,
        ref == null ? null : _refOf(ref),
      );
      final where = moved == 0
          ? 'It does not scroll further.'
          : 'Now at $percent %.';
      return '$where Visible:\n${await page.visible()}';
    });
  }
}

final class BrowserBackTool extends BrowserTool {
  const BrowserBackTool._(super._pages) : super._();

  @override
  ToolDescriptor get _descriptor => BrowserTool._describe(
    'browser_back',
    'Goes back to the page before.',
    schema(const {}),
  );

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async =>
      _looking(request, request.say('Go back to the previous page'));

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final page = _page(request);
    return _on(request, page, () async {
      if (!await page.back()) {
        throw const PhoneToolError('There is no page before this one.');
      }
      return page.changes();
    });
  }
}
