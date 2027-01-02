import 'package:fc_core/fc_core.dart';

import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../net/home_hosts.dart';
import '../net/safe_http.dart';
import '../pipeline/result_shaper.dart';
import '../schema.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import '../tool_traits.dart';
import 'browser_hint.dart';
import 'video_page.dart';
import 'web_page.dart';
import 'web_region.dart';

/// `web_extract`: the readable text of web pages.
final class WebExtractTool extends Tool
    implements HasVariableRisk, NamesTargets, OpensAddresses {
  WebExtractTool(this._kernel, this._http, this._shaper, this._home);

  static const int _maxUrls = 5;
  static const int _defaultChars = 15000;

  /// Less than this is what a page says while its scripts have not run.
  static const int _fewChars = 200;

  /// Less than this is hidden in many pages, such as menus that open.
  static const int _muchHidden = 1000;

  final Kernel _kernel;
  final SafeHttp _http;
  final ResultShaper _shaper;
  final HomeHosts _home;

  @override
  final ToolDescriptor descriptor = ToolDescriptor(
    name: 'web_extract',
    description:
        'Read web pages as Markdown. When a message of the user names an '
        'address, read it at once, unless it is plain that they want something '
        'else with it. Of a long page you get the beginning and '
        'the end, and a path to read the rest with read_file. Cannot read PDF '
        'files (pdf does), or pages that need a login or scripts. Of a video on '
        'YouTube you get what is written about it, not its words. A device at '
        'home works once the user has allowed it in the settings.',
    parameters: schema(
      {
        'urls': list(text(), 'Up to 5 addresses.', max: _maxUrls),
        'char_limit': integer(
          'Most characters per page (default 15000).',
          min: 2000,
        ),
      },
      required: ['urls'],
    ),
    toolset: 'web',
    isEager: true,
    isParallelSafe: true,
    hasUntrustedOutput: true,
    timeout: const Duration(seconds: 90),
  );

  @override
  ToolRisk get lowestRisk => ToolRisk.read;

  /// What a device at home tells is nobody else's business.
  @override
  ToolRisk riskOf(JsonMap arguments) =>
      arguments.strings('urls').map(webUrlIn).any(_home.holds)
      ? ToolRisk.readPrivate
      : ToolRisk.read;

  @override
  ArgumentNames namesIn(JsonMap arguments) => {
    'urls': arguments.strings('urls').map(namesOfUrl).toList(),
  };

  @override
  List<WebRequest> requestsOf(JsonMap arguments) => [
    for (final url in arguments.strings('urls'))
      if (webUrlIn(url) case final address? when !_home.holds(address))
        WebRequest(address),
  ];

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) {
    final urls = arguments.strings('urls');
    final atHome = {
      for (final url in urls.map(webUrlIn))
        if (_home.holds(url)) url!.host,
    };
    // An answer that is kept counts for one device.
    final device = atHome.length == 1 ? atHome.single : null;
    return ToolActionSummary(
      action: urls.join('\n'),
      explanation: say('Reads web pages.'),
      scope: device == null ? null : 'GET $device',
      scopeLabel: device == null
          ? null
          : say('reading from {host}', {'host': device}),
      facts: ActionFacts(site: _siteOf(urls)),
    );
  }

  /// Null when there are several.
  static String? _siteOf(List<String> urls) =>
      switch ({for (final url in urls) ?Uri.tryParse(url.trim())?.host}) {
        final hosts when hosts.length == 1 && hosts.single.isNotEmpty =>
          hosts.single,
        _ => null,
      };

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    final urls = arguments
        .strings('urls')
        .map((url) => url.trim())
        .where((url) => url.isNotEmpty)
        .toSet()
        .toList();
    if (urls.isEmpty) throw const ToolFailure('Give at least one address.');
    if (urls.length > _maxUrls) {
      throw const ToolFailure('At most 5 addresses at a time.');
    }
    final budget = _shaper.budgetFor(context.agentId);
    // A little less than the result may have, for the lines around the pages.
    final most = (budget - 1000) ~/ urls.length - 400;
    final limit = (arguments.integer('char_limit') ?? _defaultChars).clamp(
      1000,
      most < 1000 ? 1000 : most,
    );
    final pages = await Future.wait([
      for (final (index, url) in urls.indexed)
        _extract(url, index, limit, context),
    ]);
    return ToolResult(
      text: pages.map((page) => page.text).join('\n\n---\n\n'),
      isError: pages.every((page) => page.isError),
      summary: urls.length == 1
          ? pages.single.summary
          : context.say('{read} of {count} pages', {
              'read': pages.where((page) => !page.isError).length,
              'count': urls.length,
            }),
      wasExecuted: pages.any((page) => page.wasExecuted),
    );
  }

  Future<ToolResult> _extract(
    String url,
    int index,
    int limit,
    ToolContext context,
  ) async {
    try {
      final address = parseWebUrl(url);
      if (videoPageOf(address, keepsToSite: context.keepsToSite)
          case final video?) {
        return await _video(video, index, limit, context);
      }
      final page = await fetchPage(
        _http,
        address,
        cancel: context.cancel,
        keepsToSite: context.keepsToSite,
        reach: _home.reachOf(address),
        region: WebRegion.of(_kernel.host.status.locale),
      );
      final heading = _heading(page);
      final sizes = page.sizes;
      final hasFew = sizes != null && page.text.length < _fewChars;
      final hidesMuch =
          sizes != null &&
          sizes.hidden > _muchHidden &&
          sizes.hidden > sizes.shown;
      final canBrowse = (hasFew || hidesMuch) && hasBrowser(_kernel, context);
      if (page.text.isEmpty) {
        final needsScripts =
            hidesMuch || sizes == null || sizes.shown < _fewChars;
        return ToolResult.error(
          '$heading\n\n${needsScripts ? 'The page has no readable text. It '
                    'probably needs scripts.' : 'The page shows only menus, '
                    'forms or buttons, and no other text.'}'
          '${canBrowse ? ' Open it with $browserTool, which ${needsScripts ? 'runs' : 'can use'} them.' : ''}',
        );
      }
      return ToolResult(
        text: [
          heading,
          _shortened(page, index, limit, context),
          if (hidesMuch)
            '[More text of this page is hidden than shown, perhaps until its '
                'scripts run.'
                '${canBrowse ? ' Open it with $browserTool to see what it shows then.' : ''}]'
          else if (canBrowse)
            '[This is little text. If the page needs scripts to show the rest, '
                'open it with $browserTool.]',
        ].join('\n\n'),
        summary: page.title.isEmpty ? '${page.url}' : oneLine(page.title, 80),
      );
    } on ToolFailure catch (failure) {
      return ToolResult.error(
        'URL: $url\n\n${failure.message}'
        '${failure.problem == blockedPage && hasBrowser(_kernel, context) ? ' It may open with $browserTool (find it with tool_search).' : ''}',
        wasExecuted: failure.wasExecuted,
      );
    } on SafeHttpException catch (error) {
      return ToolResult.error(
        'URL: $url\n\n${HomeHosts.reasonOf(error, parseWebUrl(url))}',
        wasExecuted: error.wasSent,
      );
    }
  }

  static String _heading(FetchedPage page) => [
    'URL: ${page.url}',
    if (page.title.isNotEmpty) 'Title: ${oneLine(page.title, 300)}',
  ].join('\n');

  Future<ToolResult> _video(
    Uri address,
    int index,
    int limit,
    ToolContext context,
  ) async {
    final page = await fetchVideo(
      _http,
      address,
      cancel: context.cancel,
      keepsToSite: context.keepsToSite,
      region: WebRegion.of(_kernel.host.status.locale),
    );
    return ToolResult(
      text: [
        _heading(page),
        // Before the text, which is long and comes from a stranger. Without it
        // models sum up a video from its title.
        '[The words of this video were not read, only what YouTube writes about '
            'it. Tell the user so, and do not guess what is said in the video.'
            '${hasBrowser(_kernel, context) ? ' To look for a transcript, open it with $browserTool.' : ''}]',
        _shortened(page, index, limit, context),
      ].join('\n\n'),
      summary: oneLine(page.title, 80),
    );
  }

  String _shortened(
    FetchedPage page,
    int index,
    int limit,
    ToolContext context,
  ) {
    final text = page.text;
    final cut = page.wasCut ? '\n\n[The page is longer than 5 MB.]' : '';
    if (text.length <= limit) return '$text$cut';
    final sessionId = context.sessionId;
    final path = sessionId == null
        ? null
        : _shaper.spill.save(
            text,
            sessionId: sessionId,
            name: '${context.callId ?? 'page'}-page${index + 1}',
            isUntrusted: true,
          );
    return '${middleCut(text, limit)}$cut\n\n'
        '[${text.length} characters in all.'
        '${path == null ? '' : ' Read the rest with read_file on $path.'}]';
  }
}
