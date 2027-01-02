part of 'browser_tools.dart';

final class BrowserSnapshotTool extends BrowserTool {
  const BrowserSnapshotTool._(super._pages) : super._();

  static const List<String> _views = [
    'outline',
    'text',
    'picture',
    'html',
    'requests',
  ];

  @override
  ToolDescriptor get _descriptor => BrowserTool._describe(
    'browser_snapshot',
    'The open page again: its outline with references, its main text for '
        'reading with the addresses of links, a picture of the visible part, '
        'its code, or the list of what it has loaded. Never make up an '
        'address: view text has them.',
    schema({
      'view': choice(_views, 'Default outline'),
      'ref': string('Only this part, with lists in full. Not for requests'),
      'offset': integer('Line to go on from'),
      'filter': string('Only requests with this in their line'),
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
    final part = ref == null ? null : _refOf(ref);
    if (view == 'picture') {
      try {
        return await _picture(request, page, part);
      } on StaleReference {
        // Answered by the page as it is now, like everywhere.
        return _on(request, page, () => throw StaleReference(part!));
      }
    }
    final filter = args.text('filter', max: 200);
    return _on(
      request,
      page,
      () => switch (view) {
        'text' => page.article(ref: part, offset: offset),
        'html' => page.html(ref: part, offset: offset),
        'requests' => page.requests(filter: filter, offset: offset),
        _ => page.outline(ref: part, offset: offset),
      },
    );
  }

  Future<ToolResult> _picture(
    ToolRequest request,
    BrowserPage page,
    String? ref,
  ) async {
    final file = await request.wait(
      page.alone(() => page.picture(ref: ref)),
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
        text: ref == null
            ? 'The visible part of ${page.host}.'
            : 'What can be seen of $ref on ${page.host}.',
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

  static const List<String> _directions = ['back', 'forward'];

  @override
  ToolDescriptor get _descriptor => BrowserTool._describe(
    'browser_back',
    'Goes back to the page before, or forward again.',
    schema({'direction': choice(_directions, 'Default back')}),
  );

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async => _looking(
    request,
    _goesForward(request)
        ? request.say('Go forward to the next page')
        : request.say('Go back to the previous page'),
  );

  static bool _goesForward(ToolRequest request) =>
      request.arguments.choice('direction', _directions, 'back') == 'forward';

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final goesForward = _goesForward(request);
    final page = _page(request);
    return _on(request, page, () async {
      if (!await (goesForward ? page.forward() : page.back())) {
        throw PhoneToolError(
          goesForward
              ? 'There is no page after this one.'
              : 'There is no page before this one.',
        );
      }
      return page.changes();
    });
  }
}
