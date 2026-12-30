import 'package:fc_core/fc_core.dart';

import '../../api/principal.dart';
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../addresses/command_requests.dart';
import '../addresses/earlier_sites.dart';
import '../addresses/given_addresses.dart';
import '../addresses/own_requests.dart';
import '../addresses/web_address.dart';
import '../tool_traits.dart' show WebRequest;
import 'session_state.dart';
import 'stranger_text.dart';
import 'surface_resolver.dart';

/// Guards the way out that every address is: a server gets all that stands in
/// one, and text of a stranger can tell the agent what to put there.
///
/// So as long as such text is in anything the model still sees, the agent opens
/// only what somebody has given to it, and asks about everything it has put
/// together itself. What the person it talks to writes does not start that: they
/// can ask for what the agent knows. What earlier runs of a routine have told or
/// written down starts it only for the sites that stand there ([EarlierSites]).
final class OwnRequestRule {
  const OwnRequestRule(
    this._kernel,
    this._states,
    this._strangers,
    this._given,
  );

  final Kernel _kernel;
  final ToolSessionStates _states;
  final StrangerText _strangers;
  final GivenAddresses _given;

  /// What a call would send that nobody else has written, also to sites that
  /// were allowed before. [openSite] is the site of the page that is open, when
  /// it is known.
  List<OwnRequest> of(
    Tool tool,
    JsonMap arguments,
    ToolContext context, {
    required Origin origin,
    String? openSite,
  }) {
    final sessionId = context.sessionId;
    if (sessionId == null) return const [];
    var requests = requestsIn(tool, arguments);
    if (requests.isEmpty) return const [];
    if (!_strangers.wasRead(context, origin)) {
      requests = EarlierSites(
        _kernel,
        _given,
      ).among(requests, {sessionId, ?origin.sessionId});
    }
    return ownRequests(
      requests,
      given: _given,
      sessionId: sessionId,
      openSite: openSite,
      allows: (site) => _allows(site, context, origin),
    );
  }

  /// Whether the user has allowed the site of [url] for good, and nothing in it
  /// leads on to another one.
  bool isAllowedSite(Uri url, ToolContext context, Origin origin) {
    final site = WebAddress.of(url)?.site;
    final sessionId = context.sessionId;
    bool allows(String site) => _allows(site, context, origin);
    return site != null &&
        sessionId != null &&
        allows(site) &&
        ownRequests(
          [WebRequest(url)],
          given: _given,
          sessionId: sessionId,
          allows: allows,
        ).every((request) => request.isAllowed);
  }

  /// The site that keeps [url] from being open once its own is allowed: one whose
  /// address was put into it.
  String? siteBehind(Uri url, ToolContext context, Origin origin) =>
      switch (context.sessionId) {
        final sessionId? => ownRequests(
          [WebRequest(url)],
          given: _given,
          sessionId: sessionId,
          allows: (site) => _allows(site, context, origin),
        ).firstOrNull?.beyond,
        null => null,
      };

  /// Whether the user has said that the agent may use [site] as it likes: by an
  /// answer to this question, or to one of a tool about that site.
  bool _allows(String site, ToolContext context, Origin origin) {
    final states = [
      for (final id in {?context.sessionId, ?origin.sessionId}) _states.of(id),
    ];
    final hasRules = origin.isOwner || origin.surface == Surface.scheduled;
    if (_isAllowedInRoutine(site, origin)) return true;
    return _permissionsFor(site).any(
      (rule) =>
          states.any((state) => state.isGranted(rule.$1, rule.$2)) ||
          hasRules &&
              _kernel.store.rules.allows(
                agentId: context.agentId,
                toolName: rule.$1,
                scope: rule.$2,
                now: _kernel.now,
              ),
    );
  }

  /// Whether the user has allowed [site] for the routine that runs, whichever
  /// agent works in it. Only this rule is about a site: that of a tool covers all
  /// the tool does.
  bool _isAllowedInRoutine(String site, Origin origin) {
    final sessionId = origin.sessionId;
    if (origin.surface != Surface.scheduled || sessionId == null) return false;
    final jobId = _kernel.store.cron.jobOf(sessionId);
    return jobId != null &&
        _kernel.store.rules.allowsInRoutine(
          toolName: siteRuleName,
          jobId: jobId,
          scope: scopeOf(site),
          now: _kernel.now,
        );
  }

  /// Whether an answer kept for [scope] under [name] would settle the question
  /// about [own] the next time. Only then it is offered.
  static bool settles(String name, String? scope, List<OwnRequest> own) =>
      own.every(
        (request) => switch (request) {
          OwnRequest(:final site?, beyond: null) => _permissionsFor(
            site,
          ).any((rule) => rule == (name, scope)),
          _ => false,
        },
      );

  /// The names and scopes under which a site can be allowed.
  static List<(String, String)> _permissionsFor(String site) => [
    (siteRuleName, scopeOf(site)),
    ('browser_act', 'act $site'),
    for (final scheme in const ['https', 'http']) ...[
      ('open', 'url $scheme://$site'),
      ('media', 'play $scheme://$site'),
    ],
    for (final method in const ['GET', 'POST', 'PUT', 'PATCH'])
      ('http_request', '$method $site'),
  ];

  /// For the model when nobody can be asked. `run_report.dart` of the app finds
  /// in it which sites the user can allow.
  static String refusalOf(List<OwnRequest> own) {
    final sites = {for (final request in own) ...request.missing};
    return 'Nobody is here to allow an address at '
        '${sites.isEmpty ? 'this site' : sites.join(', ')} '
        'that you have put together yourself. Text from others is in this '
        'conversation, so without a yes only addresses work that were given to '
        'you: in the task or a message, or as a link on a page or in a search '
        'result. Search for what you need, or follow a link from a page.';
  }
}
