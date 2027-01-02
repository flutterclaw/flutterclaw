import 'dart:async' show TimeoutException;

import 'package:collection/collection.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/phone.dart';
import '../../phone/phone_error.dart';
import '../../phone/sign_ins.dart';
import '../../phone/web_view.dart';
import '../phone_tool.dart';
import '../support/card.dart';
import '../support/output.dart';
import '../support/schema.dart';
import '../support/secrets.dart';
import 'browser_page.dart';
import 'browser_pages.dart';
import 'browser_steps.dart';
import 'page_code.dart';
import 'page_files.dart';
import 'page_judge.dart';
import 'page_key.dart';
import 'page_outline.dart';
import 'page_sites.dart';
import 'page_tabs.dart';
import 'sign_in_keeper.dart';
import 'user_agents.dart';
import 'web_addresses.dart';

part 'browser_click_tools.dart';
part 'browser_deed_tools.dart';
part 'browser_file_tool.dart';
part 'browser_script_tool.dart';
part 'browser_sign_ins_tool.dart';
part 'browser_tab_tools.dart';
part 'browser_view_tools.dart';

/// The browser of the agents. All of its tools work on the same pages, so they
/// are made together.
///
/// [addresses] decides what may be opened. The list may contain each tool once.
/// Files come through [http], which only tests give.
List<PhoneTool> browserTools({
  WebAddresses? addresses,
  Duration idle = const Duration(minutes: 10),
  SafeHttp? http,
}) {
  final allowed = addresses ?? WebAddresses();
  final pages = BrowserPages(allowed, idle: idle);
  return [
    BrowserNavigateTool._(pages),
    BrowserSnapshotTool._(pages),
    BrowserClickTool._(pages),
    BrowserTypeTool._(pages),
    BrowserScrollTool._(pages),
    BrowserBackTool._(pages),
    BrowserWaitTool._(pages),
    BrowserTabsTool._(pages),
    BrowserActTool._(pages),
    BrowserDownloadTool._(pages, PageFiles(allowed, http: http)),
    BrowserScriptTool._(pages),
    BrowserAskUserTool._(pages),
    BrowserSignInsTool._(pages),
  ];
}

const String _refHelp = 'Such as e12, from the page';

sealed class BrowserTool extends PhoneTool {
  const BrowserTool._(this._pages);

  final BrowserPages _pages;

  ToolDescriptor get _descriptor;

  Map<String, ToolRisk> get _risks => const {};

  /// The argument with an address that is loaded, and the one with words that
  /// go into the page.
  String? get _addressArgument => null;
  String? get _textArgument => null;

  Map<String, HostRecipient> get _recipients => const {};

  @override
  HostTool? offer(Phone phone) => phone.webViews == null
      ? null
      : HostTool(
          descriptor: _descriptor,
          actionRisks: _risks,
          addressArgument: _addressArgument,
          pageTextArgument: _textArgument,
          recipients: _recipients,
          // The pages know the accounts the owner signed in to.
          isOwnerOnly: true,
        );

  @override
  Future<void> close() => _pages.close();

  String? _host(ToolRequest request) => _pages.hostOf(_conversation(request));

  /// A card about looking at pages, which changes nothing.
  ToolActionSummary _looking(
    ToolRequest request,
    String deed, {
    List<String?> lines = const [],
    String? site,
  }) {
    final say = request.say;
    return card(
      say,
      deed,
      explanation: say('It uses a browser of its own on this phone.'),
      site: site ?? _host(request),
      lines: lines,
      always: (scope: 'look', label: say('looking at web pages')),
    );
  }

  /// A card about something at [site] in the name of the user, who can allow it
  /// there for good if there is an [always], except where they talk to agents.
  static ToolActionSummary _atSite(
    ToolRequest request,
    String deed, {
    required String operation,
    required String site,
    required String explanation,
    required Always? always,
    List<String?> lines = const [],
    String? body,
    bool isWhole = false,
    String? obstacle,
  }) => card(
    request.say,
    deed,
    operation: operation,
    explanation: explanation,
    site: site,
    lines: lines,
    body: body,
    canBeUndone: false,
    always: site.isEmpty || isMessenger(site) ? null : always,
    standsAfterStrangers: true,
    isWhole: isWhole,
    obstacle: obstacle,
  );

  static ToolDescriptor _describe(
    String name,
    String description,
    JsonMap parameters, {
    ToolRisk risk = ToolRisk.read,
    bool needsForeground = false,
    bool waitsForUser = false,
    Duration timeout = const Duration(seconds: 90),
    List<String> pathArguments = const [],
  }) => ToolDescriptor(
    name: name,
    toolset: 'browser',
    description: description,
    parameters: parameters,
    risk: risk,
    hasUntrustedOutput: true,
    needsForeground: needsForeground,
    waitsForUser: waitsForUser,
    timeout: timeout,
    pathArguments: pathArguments,
  );

  static String _conversation(ToolRequest request) =>
      '${request.context.agentId}\n${request.context.sessionId ?? ''}';

  BrowserPage _page(ToolRequest request) => _pages.of(_conversation(request));

  static WebViews _viewsOf(ToolRequest request) =>
      request.phone.webViews ??
      (throw const PhoneToolError('This phone has no browser for agents.'));

  Future<BrowserPage> _open(ToolRequest request, {bool isNew = false}) =>
      request.wait(
        _pages.openFor(
          _conversation(request),
          views: _viewsOf(request),
          isNew: isNew,
        ),
      );

  /// What became of [page], or the tab that it has opened.
  Future<String> _outcome(ToolRequest request, BrowserPage page) async {
    final window = page.takeWindow();
    return window == null
        ? await page.changes()
        : await _beside(request, page, window);
  }

  /// Opens [address] in a tab of its own, as the user would see it happen.
  Future<String> _beside(
    ToolRequest request,
    BrowserPage page,
    Uri address,
  ) async {
    final conversation = _conversation(request);
    final before = _pages.tabsOf(conversation).current;
    BrowserPage? made;
    try {
      final tab = made = await _open(request, isNew: true);
      await tab.alone(() => tab.go(address, request.cancel));
      final now = _pages.tabsOf(conversation).current.number;
      return [
        ...page.takeTidings(),
        'It opened in tab $now, which is the current one now. Tab '
            '${before.number} is still there: go back to it with browser_tabs.',
        await tab.outline(),
      ].join('\n');
    } on Exception catch (error) {
      if (made != null) {
        await _pages.closePage(conversation, made, backTo: before);
      }
      final why = switch (error) {
        PhoneToolError(:final message) ||
        PhoneFailed(:final message) => message,
        _ => throw error,
      };
      return 'A new tab with ${shownAddress(address)} was not opened. $why\n'
          '${await page.changes()}';
    }
  }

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
  String get _addressArgument => 'url';

  @override
  ToolDescriptor get _descriptor => BrowserTool._describe(
    'browser_navigate',
    'Opens a web page in a real browser and returns its outline, in which '
        'everything usable has a reference such as [e12]. For pages that need '
        'scripts, clicks or a login; to just read a page, web_extract is '
        'quicker.',
    schema(
      {'url': string(), 'new_tab': boolean('Keep the page that is open')},
      required: ['url'],
    ),
  );

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async {
    final url = _addressOf(request.arguments.require('url', max: 8000));
    return _looking(
      request,
      request.say('Open a web page'),
      site: url.authority,
      lines: [
        request.say('Address: {address}', {'address': oneLineOf('$url', 2000)}),
      ],
    );
  }

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final url = _addressOf(request.arguments.require('url', max: 8000));
    final isNew = request.arguments.flag('new_tab') ?? false;
    final conversation = BrowserTool._conversation(request);
    final page = await _open(request, isNew: isNew);
    return _on(request, page, () async {
      try {
        await page.go(url, request.cancel, isNamed: true);
      } on Exception {
        if (isNew) await _pages.closePage(conversation, page);
        rethrow;
      }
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
