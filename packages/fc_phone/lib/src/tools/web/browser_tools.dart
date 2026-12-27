import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/phone.dart';
import '../../phone/phone_error.dart';
import '../phone_tool.dart';
import '../support/output.dart';
import '../support/schema.dart';
import 'browser_page.dart';
import 'browser_pages.dart';
import 'browser_steps.dart';
import 'page_judge.dart';
import 'web_addresses.dart';

part 'browser_deed_tools.dart';

/// The browser of the agents. All of its tools work on the same pages, so they
/// are made together.
///
/// [addresses] decides what may be opened. The list may contain each tool once.
List<PhoneTool> browserTools({
  WebAddresses? addresses,
  Duration idle = const Duration(minutes: 10),
}) {
  final pages = BrowserPages(addresses ?? WebAddresses(), idle: idle);
  return [
    BrowserNavigateTool._(pages),
    BrowserSnapshotTool._(pages),
    BrowserClickTool._(pages),
    BrowserTypeTool._(pages),
    BrowserScrollTool._(pages),
    BrowserBackTool._(pages),
    BrowserActTool._(pages),
    BrowserAskUserTool._(pages),
  ];
}

const String _refHelp = 'Such as e12, from the page';

sealed class BrowserTool extends PhoneTool {
  const BrowserTool._(this._pages);

  final BrowserPages _pages;

  ToolDescriptor get _descriptor;

  Map<String, ToolRisk> get _risks => const {};

  @override
  HostTool? offer(Phone phone) => phone.webViews == null
      ? null
      : HostTool(descriptor: _descriptor, actionRisks: _risks);

  @override
  Future<void> close() => _pages.close();

  static ToolDescriptor _describe(
    String name,
    String description,
    JsonMap parameters, {
    ToolRisk risk = ToolRisk.read,
    bool needsForeground = false,
    Duration timeout = const Duration(seconds: 90),
  }) => ToolDescriptor(
    name: name,
    toolset: 'browser',
    description: description,
    parameters: parameters,
    risk: risk,
    hasUntrustedOutput: true,
    needsForeground: needsForeground,
    timeout: timeout,
  );

  static String _conversation(ToolRequest request) =>
      '${request.context.agentId}\n${request.context.sessionId ?? ''}';

  BrowserPage _page(ToolRequest request) => _pages.of(_conversation(request));

  /// Runs [work] on the page. When a reference is out of date, the answer is
  /// the page as it is now.
  Future<ToolResult> _on(
    ToolRequest request,
    BrowserPage page,
    Future<String> Function() work,
  ) => request.wait(
    page.alone(() async {
      request.cancel.throwIfCancelled();
      try {
        return ToolResult(text: await work());
      } on StaleReference catch (error) {
        // Not an error result, whose text would be cut. And not one that says
        // that nothing ran: the runtime would take the page for our words.
        return ToolResult(
          text:
              'Nothing was done: ${error.ref} is not on the page any more. The '
              'page has changed to this:\n${await page.outline()}',
        );
      } on _NeedsUser catch (error) {
        return ToolResult.error(error.message, wasExecuted: false);
      } on PhoneToolError catch (error) {
        // It may quote the page as well.
        return ToolResult.error(error.message);
      }
    }),
  );
}

/// Only the user may allow what was asked for. The [message] tells the model
/// what to call, so it must be taken as ours: it holds no words of the page.
final class _NeedsUser implements Exception {
  const _NeedsUser(this.message);

  final String message;
}

final RegExp _refPattern = RegExp(r'^[\[@]?(?:ref=)?(e\d{1,9})\]?$');

String _refOf(String text) =>
    _refPattern.firstMatch(text)?[1] ??
    (throw PhoneToolError(
      '"${oneLineOf(text, 40)}" is not a reference of the page. They look like '
      'e12.',
    ));

final class BrowserNavigateTool extends BrowserTool {
  const BrowserNavigateTool._(super._pages) : super._();

  @override
  ToolDescriptor get _descriptor => BrowserTool._describe(
    'browser_navigate',
    'Opens a web page in a real browser and returns its outline, in which '
        'everything usable has a reference such as [e12]. For pages that need '
        'scripts, clicks or a login; to just read a page, web_extract is '
        'quicker.',
    schema({'url': string()}, required: ['url']),
  );

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final url = _addressOf(request.arguments.require('url', max: 8000));
    final views = request.phone.webViews;
    if (views == null) {
      throw const PhoneToolError('This phone has no browser for agents.');
    }
    final page = await request.wait(
      _pages.openFor(
        BrowserTool._conversation(request),
        profile: request.context.agentId,
        views: views,
      ),
    );
    return _on(request, page, () async {
      await page.go(url, request.cancel);
      return page.outline();
    });
  }

  static Uri _addressOf(String text) {
    final url = Uri.tryParse(
      RegExp('^[a-z][a-z0-9+.-]*:(?!\\d)', caseSensitive: false).hasMatch(text)
          ? text
          : 'https://$text',
    );
    if (url == null || !const {'http', 'https'}.contains(url.scheme)) {
      throw const PhoneToolError(
        'Only http and https addresses can be opened.',
      );
    }
    if (url.host.isEmpty) {
      throw PhoneToolError('"${oneLineOf(text, 80)}" is not a web address.');
    }
    return url;
  }
}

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

final class BrowserClickTool extends BrowserTool {
  const BrowserClickTool._(super._pages) : super._();

  @override
  ToolDescriptor get _descriptor => BrowserTool._describe(
    'browser_click',
    'Follows a link, or opens and closes something on the page: menus, tabs, '
        'dialogs, cookie questions, "Show more". Refuses what sends or changes '
        'something; that is for browser_act. Returns what changed.',
    schema({'ref': string(_refHelp)}, required: ['ref']),
  );

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final ref = _refOf(request.arguments.require('ref', max: 40));
    final page = _page(request);
    return _on(request, page, () async {
      final facts = await page.look(ref);
      final what = '$ref (${facts.role} "${oneLineOf(facts.name, 100)}")';
      if (facts.isDisabled) {
        throw PhoneToolError('$what cannot be used at the moment.');
      }
      if (facts.isDownload) {
        throw PhoneToolError('$what is a download. Files are not downloaded.');
      }
      if (linkOf(facts) case final link?) {
        if (!const {'http', 'https'}.contains(link.scheme)) {
          throw PhoneToolError(
            '$what leads to another app: ${shownAddress(link)}',
          );
        }
        await page.go(link, request.cancel);
        return page.changes();
      }
      final (:deed, :reason) = judgeTap(facts);
      if (deed != Deed.look) {
        throw _NeedsUser(
          '$ref was not tapped. $reason The user has to agree: call '
          'browser_act with action ${deed == Deed.commit ? 'commit' : 'act'}, '
          'site ${page.host}, and one step with ref $ref and its name.',
        );
      }
      await page.tap(ref, request.cancel);
      return page.changes();
    });
  }
}

final class BrowserTypeTool extends BrowserTool {
  const BrowserTypeTool._(super._pages) : super._();

  @override
  ToolDescriptor get _descriptor => BrowserTool._describe(
    'browser_type',
    'Searches: puts text into a search or filter field and presses Enter. '
        'Other fields are for browser_act.',
    schema(
      {
        'ref': string(_refHelp),
        'text': string(),
        'submit': boolean('Press Enter; default true'),
      },
      required: ['ref', 'text'],
    ),
  );

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final args = request.arguments;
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
      return page.changes();
    });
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
