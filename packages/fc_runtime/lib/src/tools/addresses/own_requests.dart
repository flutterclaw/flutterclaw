import 'dart:math';

import 'package:fc_core/fc_core.dart';

import '../../api/catalog.dart' show ApprovalRule;
import '../../api/tool.dart';
import '../net/host_name.dart';
import '../text_window.dart';
import '../tool_traits.dart';
import 'address_finder.dart';
import 'given_addresses.dart';
import 'web_address.dart';

/// Under this name an answer is kept that holds for all tools that open
/// addresses.
const String siteRuleName = ApprovalRule.ofSites;

/// What the agent has put together itself for one request.
final class OwnRequest {
  const OwnRequest({
    required this.words,
    this.site,
    this.beyond,
    this.isInPage = false,
    this.isAllowed = false,
  });

  /// Null when only the tool knows which page is open.
  final String? site;

  /// The part nobody has given, as people read it. Empty when it is the site.
  final String words;

  /// Another site whose address is a part of this one, and that was not given
  /// either. Some sites send a request on to the address they find in it.
  final String? beyond;

  /// Whether it goes into the page that is open, instead of opening one.
  final bool isInPage;

  /// Whether the site may get such things without a question.
  final bool isAllowed;
}

/// Finds in [requests] what nobody but the agent itself can have come up with.
///
/// [allows] tells which sites the user has allowed to get it.
List<OwnRequest> ownRequests(
  Iterable<WebRequest> requests, {
  required GivenAddresses given,
  required String sessionId,
  required bool Function(String site) allows,
  String? openSite,
}) => [
  for (final request in requests)
    ?_ownRequest(request, given, sessionId, allows, openSite),
];

OwnRequest? _ownRequest(
  WebRequest request,
  GivenAddresses given,
  String sessionId,
  bool Function(String site) allows,
  String? openSite,
) {
  final address = switch (request.address) {
    final url? => WebAddress.of(url),
    null => null,
  };
  if (address == null) {
    // What the user said themselves is theirs to send, such as a link into an
    // app.
    if (request.additions.every((text) => given.isSaid(sessionId, text))) {
      return null;
    }
    final site = switch (request.isInPage ? openSite : null) {
      final host? => switch (Uri.tryParse('https://$host')) {
        final url? when url.host.isNotEmpty => WebAddress.siteOf(url),
        _ => null,
      },
      null => null,
    };
    return OwnRequest(
      site: site,
      words: request.additions.join('\n'),
      isInPage: request.isInPage,
      isAllowed: site != null && allows(site),
    );
  }
  final length = given.givenLength(sessionId, address);
  final isGiven = length == address.text.length;
  if (isGiven && request.additions.isEmpty) return null;
  final beyond = isGiven ? null : _beyond(address, given, sessionId, allows);
  return OwnRequest(
    site: address.site,
    words: [
      if (!isGiven)
        _readable(address.text.substring(max(length, address.start))),
      ...request.additions,
    ].where((text) => text.isNotEmpty).join('\n'),
    beyond: beyond,
    isAllowed: beyond == null && allows(address.site),
  );
}

/// The site of an address inside of [address] that was not given and is not
/// allowed.
String? _beyond(
  WebAddress address,
  GivenAddresses given,
  String sessionId,
  bool Function(String site) allows,
) {
  String? found;
  final rest = address.text.substring(address.start);
  for (final text in {rest, _decoded(rest), _decoded(_decoded(rest))}) {
    findAddresses(text, onlyWithScheme: true, (url) {
      final inner = WebAddress.of(url);
      if (inner == null ||
          inner.site == address.site ||
          allows(inner.site) ||
          given.givenLength(sessionId, inner) == inner.text.length) {
        return;
      }
      found ??= inner.site;
    });
  }
  return found;
}

/// The end of an address without the codes, each parameter on its own.
String _readable(String text) => text
    .replaceFirst(RegExp('^[/?&#]'), '')
    .split('&')
    .map(_decoded)
    .where((part) => part.isNotEmpty)
    .join(', ');

String _decoded(String text) {
  try {
    return Uri.decodeQueryComponent(text);
  } on ArgumentError {
    return text;
  }
}

/// The card about [own], in words of ours. A site is named in the letters that
/// go over the network, because others can look like those of a known name, and
/// what these letters mean stands behind it.
ToolActionSummary cardOf(List<OwnRequest> own, Phrases say) {
  final sites = {for (final request in own) request.site};
  final site = sites.length == 1 ? sites.single : null;
  final canBeKept = site != null && own.every((item) => item.beyond == null);
  return ToolActionSummary(
    action: own.map((item) => _line(item, say)).toSet().join('\n'),
    explanation: aboutOwnRequests(say),
    scope: canBeKept ? scopeOf(site) : null,
    scopeLabel: canBeKept
        ? say('opening pages of {site}', {'site': site})
        : null,
  );
}

/// Why somebody is asked about something as harmless as opening a page.
String aboutOwnRequests(Phrases say) => say(
  'Text from a stranger is in this chat, and the agent itself has written what '
  'is sent to the site. It could give away something the agent knows, so you '
  'are asked.',
);

/// What a permission for [site] covers.
String scopeOf(String site) => ApprovalRule.scopeOfSite(site);

String _line(OwnRequest request, Phrases say) {
  final words = movedIn(request.words, maxLength: _maxWords, say: say);
  final site = switch (request.site) {
    final site? => switch (readableHost(site)) {
      final letters? => '$site ($letters)',
      null => site,
    },
    null => null,
  };
  final line = switch (site) {
    null when request.isInPage => say('Send to the page that is open: {what}', {
      'what': words,
    }),
    null => say('Send to the internet: {what}', {'what': words}),
    final site when request.isInPage => say('Send to {site}: {what}', {
      'site': site,
      'what': words,
    }),
    final site when words.isEmpty => say('Open {site}', {'site': site}),
    final site => say('Open {site} with: {what}', {
      'site': site,
      'what': words,
    }),
  };
  return switch (request.beyond) {
    final beyond? =>
      '$line\n${say('It may be sent on to {site}.', {'site': beyond})}',
    null => line,
  };
}

/// As much as somebody reads before they decide, from the beginning and the end.
const int _maxWords = 1500;
