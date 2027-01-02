part of 'browser_tools.dart';

final class BrowserClickTool extends BrowserTool {
  const BrowserClickTool._(super._pages) : super._();

  @override
  ToolDescriptor get _descriptor => BrowserTool._describe(
    'browser_click',
    'Follows a link, or opens and closes something on the page: menus, tabs, '
        'dialogs, cookie questions, "Show more". Refuses what sends or changes '
        'something; that is for browser_act. Returns what changed.',
    schema(
      {
        'ref': string(_refHelp),
        'hover': boolean('Only put a mouse over it, for menus that open so'),
      },
      required: ['ref'],
    ),
  );

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async => _looking(
    request,
    request.say('Follow a link or open a part of the page'),
  );

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final ref = _refOf(request.arguments.require('ref', max: 40));
    final hovers = request.arguments.flag('hover') ?? false;
    final page = _page(request);
    return _on(request, page, () async {
      if (hovers) {
        await page.hover(ref);
        return _outcome(request, page);
      }
      final facts = await page.look(ref);
      final what = '$ref (${facts.role} "${oneLineOf(facts.name, 100)}")';
      if (facts.isDisabled) {
        throw PhoneToolError('$what cannot be used at the moment.');
      }
      if (facts.isDownload) {
        throw PhoneToolError(
          '$what is a download. ${fileHint(Uri.tryParse(facts.file), how: 'site ${page.host} and ref $ref')}',
        );
      }
      if (Uri.tryParse(facts.frame) case final frame?
          when frame.host.isNotEmpty) {
        return _beside(request, page, frame);
      }
      if (linkOf(facts) case final link? when !opensPart(facts, link)) {
        if (!const {'http', 'https'}.contains(link.scheme)) {
          throw PhoneToolError(
            '$what leads to another app: ${shownAddress(link)}',
          );
        }
        if (facts.opensWindow) return _beside(request, page, link);
        await page.go(link, request.cancel);
        return isPlaceInPage(facts, link)
            ? page.changes(
                hint:
                    'If this is a control of the page, tap it with '
                    'browser_act.',
              )
            : page.changes();
      }
      final (:deed, :reason) = judgeTap(facts);
      if (deed != Deed.look) {
        throw _NeedsUser(
          '$ref was not tapped. $reason The user has to agree: call '
          'browser_act with action ${actionFor(deed)}, '
          'site ${page.host}, and one step with ref $ref and its name.',
        );
      }
      await page.tap(ref, request.cancel);
      return _outcome(request, page);
    });
  }
}

final class BrowserTypeTool extends BrowserTool {
  const BrowserTypeTool._(super._pages) : super._();

  @override
  String get _textArgument => 'text';

  @override
  ToolDescriptor get _descriptor => BrowserTool._describe(
    'browser_type',
    'Searches: puts text into a search or filter field and presses Enter. '
        'Other fields are for browser_act. Or presses a key that only moves '
        'and closes: Escape, Tab, arrows, PageDown, PageUp, Home, End.',
    schema({
      'ref': string('Such as e12, from the page. Always with text'),
      'text': string(),
      'submit': boolean('Press Enter; default true'),
      'key': string('Instead of text, such as Escape or Shift+Tab'),
    }),
  );

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async {
    final say = request.say;
    final args = request.arguments;
    if (args.text('key', max: 40) case final key?) {
      return _looking(
        request,
        say('Press a key on a web page'),
        lines: [
          say('Key: {text}', {'text': PageKey.parse(key).shown}),
        ],
      );
    }
    return _looking(
      request,
      say('Search on a web page'),
      lines: [quoted(args.text('text', max: 500) ?? '', max: 500)],
    );
  }

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final args = request.arguments;
    if (args.text('key', max: 40) case final key?) {
      return _press(request, PageKey.parse(key));
    }
    final ref = _refOf(args.require('ref', max: 40));
    final text = args.text('text', max: 500, mayBeEmpty: true) ?? '';
    final submits = args.flag('submit') ?? true;
    final page = _page(request);
    return _on(request, page, () async {
      final facts = await page.look(ref);
      final name = oneLineOf(facts.name, 100);
      if (!facts.isText) {
        throw PhoneToolError('$ref (${facts.role} "$name") is not a field.');
      }
      final (:deed, :reason) = judgeTyping(facts);
      if (deed == Deed.never) throw _NeedsUser('$reason $askUserHint');
      if (deed != Deed.look) {
        throw _NeedsUser(
          '$ref is not for searching. The user has to agree: call '
          'browser_act with all fields and the button in one list of steps.',
        );
      }
      if (submits) {
        final (:deed, :reason) = judgeEnter(facts);
        if (deed == Deed.commit) {
          throw _NeedsUser(
            '$reason Leave Enter out with submit false, or call browser_act '
            'with action commit.',
          );
        }
      }
      await page.fill(ref, text);
      if (submits) {
        await page.enter(ref, request.cancel);
      } else {
        await page.settled();
      }
      return _outcome(request, page);
    });
  }

  Future<ToolResult> _press(ToolRequest request, PageKey key) {
    if (!key.isMoving) {
      throw PhoneToolError(
        '${key.shown} can do more than move around, so the user has to agree: '
        'call browser_act with a step that has this key.',
      );
    }
    final ref = request.arguments.text('ref', max: 40);
    final page = _page(request);
    return _on(request, page, () async {
      await page.press(ref == null ? null : _refOf(ref), key, request.cancel);
      return _outcome(request, page);
    });
  }
}
