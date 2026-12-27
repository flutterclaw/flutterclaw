import 'dart:io';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart'
    show SetupCode, SetupCodeException, SetupCodeProblem;

import '../api/machine.dart';
import '../api/trouble.dart';
import 'network_area.dart';

/// What somebody typed, pasted or scanned, before anything was asked over the
/// network.
sealed class Lead {
  const Lead({this.name});

  /// What the link calls the machine.
  final String? name;
}

/// A setup code of OpenClaw.
final class SetupLead extends Lead {
  const SetupLead(this.code, {super.name});

  final SetupCode code;
}

/// An address, of which parts can be missing.
final class AddressLead extends Lead {
  const AddressLead({
    required this.host,
    this.port,
    this.isEncrypted,
    this.path = '',
    this.secret,
    this.kind,
    super.name,
  });

  /// Without the brackets of an IPv6 address.
  final String host;
  final int? port;

  /// Null when the input does not say.
  final bool? isEncrypted;

  /// Empty, or with a slash at the beginning and none at the end.
  final String path;

  /// The access key that was part of the input.
  final String? secret;

  /// What is expected there, if the input says so.
  final MachineKind? kind;
}

/// Finds the address or the setup code in [input], which can have a line of a
/// terminal, a mail or a page around it.
///
/// Throws a [Trouble] without anything of [input] in it, because that can be a
/// secret.
Lead readPastedText(String input, {Clock clock = const SystemClock()}) {
  final text = _clean(input);
  return _setupLead(text, clock) ??
      _linkLead(text, clock) ??
      _bareLead(text) ??
      (throw _nothing);
}

const Trouble _nothing = Trouble(
  TroubleKind.notAnAddress,
  detail: 'There is no address or code in this text',
);

/// More than any code or note about an address has.
const int _maxLength = 8 * 1024;

String _clean(String input) => input
    .substring(0, min(input.length, _maxLength))
    // Invisible characters that pages put into long words.
    .replaceAll(RegExp('[\u00ad\u200b-\u200f\u2028-\u202e\u2060\ufeff]'), '')
    .replaceAll('\u00a0', ' ')
    .trim();

/// Setup codes: a link, or the code alone. Every one is the encoding of a JSON
/// object, which always begins with these letters.
final RegExp _codeStart = RegExp(
  '(?<![A-Za-z0-9_-])(oc-pair://|eyJ)',
  caseSensitive: false,
);

SetupLead? _setupLead(String text, Clock clock) {
  for (final match in _codeStart.allMatches(text).take(20)) {
    final code = _codeAt(text.substring(match.start), clock);
    if (code != null) return SetupLead(code, name: null);
  }
  return null;
}

/// The code at the beginning of [text]. Terminals and mails break long lines,
/// so pieces are added as long as they can belong to it.
SetupCode? _codeAt(String text, Clock clock) {
  var candidate = '';
  final pieces = text.split(RegExp(r'\s+')).take(40);
  for (final piece in pieces) {
    final part = RegExp(
      r'^(oc-pair://)?[A-Za-z0-9_+/=-]*',
      caseSensitive: false,
    ).stringMatch(piece)!;
    if (part.isEmpty) return null;
    candidate += part;
    final code = _parseCode(candidate, clock);
    if (code != null) return code;
    if (part.length < piece.length) return null;
  }
  return null;
}

/// Null if [text] is no setup code. Throws a [Trouble] if it is one that cannot
/// be used.
SetupCode? _parseCode(String text, Clock clock) {
  try {
    return SetupCode.parse(text, clock: clock);
  } on SetupCodeException catch (error) {
    switch (error.problem) {
      case SetupCodeProblem.malformed:
        return null;
      case SetupCodeProblem.expired:
        throw Trouble(TroubleKind.codeExpired, detail: error.message);
      case SetupCodeProblem.unsafeAddress:
        throw Trouble(TroubleKind.notEncrypted, detail: error.message);
      case SetupCodeProblem.serverLink:
        throw Trouble(TroubleKind.unsupported, detail: error.message);
    }
  } on ArgumentError {
    // Percent signs that encode nothing.
    return null;
  } on FormatException {
    // Bytes that are no text.
    return null;
  }
}

final RegExp _link = RegExp(
  r'''\b(https?|wss?|flutterclaw|openclaw|hermes)://[^\s<>"'`|\\]+''',
  caseSensitive: false,
);

Lead? _linkLead(String text, Clock clock) {
  final leads = <AddressLead>[];
  for (final match in _link.allMatches(text).take(20)) {
    final link = _trimEnd(match[0]!);
    final rest = text.replaceRange(match.start, match.end, ' ');
    switch (match[1]!.toLowerCase()) {
      case 'http' || 'https' || 'ws' || 'wss':
        final code = _parseCode(link, clock);
        if (code != null) return SetupLead(code);
        if (_webLead(link, rest) case final lead?) leads.add(lead);
      case final scheme:
        if (_appLead(scheme, link, clock) case final lead?) return lead;
    }
  }
  // Programs print the address for their own machine first, which means this
  // phone here.
  for (final lead in leads) {
    if (!isLoopbackHost(lead.host)) return lead;
  }
  return leads.firstOrNull;
}

/// Without the punctuation of the sentence around it.
String _trimEnd(String link) {
  var end = link.length;
  final hasRound = link.contains('(');
  final hasSquare = link.contains('[');
  while (end > 0) {
    final last = link[end - 1];
    final isOpen = switch (last) {
      ')' => !hasRound,
      ']' => !hasSquare,
      _ => '.,;:!?*'.contains(last),
    };
    if (!isOpen) break;
    end--;
  }
  return link.substring(0, end);
}

/// The parameters in the query and in the fragment of [uri], where credentials
/// are put so that they do not reach the server.
Map<String, String> _parametersOf(Uri uri) {
  final all = <String, String>{};
  for (final part in [uri.fragment.split('?').last, uri.query]) {
    try {
      all.addAll(Uri.splitQueryString(part));
    } on ArgumentError {
      // Percent signs that encode nothing.
    } on FormatException {
      // Bytes that are no text.
    }
  }
  return {
    for (final MapEntry(:key, :value) in all.entries)
      if (value.trim().isNotEmpty) key.toLowerCase(): value.trim(),
  };
}

String? _firstOf(Map<String, String> parameters, List<String> names) =>
    names.map((name) => parameters[name]).nonNulls.firstOrNull;

String? _secretIn(Map<String, String> parameters) => _firstOf(
  parameters,
  const ['token', 'key', 'access_key', 'accesskey', 'password'],
);

AddressLead? _webLead(String link, String rest) {
  final uri = Uri.tryParse(link);
  // A user name before the host makes one address look like another.
  if (uri == null || uri.userInfo.isNotEmpty) return null;
  final parameters = _parametersOf(uri);
  final secret = _secretIn(parameters) ?? _labelledSecret(rest);
  // The web app of OpenClaw can be told which gateway to use.
  final other = parameters['gatewayurl'];
  if (other != null) {
    return _addressIn(other, secret: secret, kind: MachineKind.openClaw);
  }
  return _addressOf(uri, secret: secret);
}

/// A link that opens an app: `openclaw://gateway?host=…&port=…&tls=1&token=…`,
/// `openclaw://gateway/add?url=…`, and our own with any of these parameters.
Lead? _appLead(String scheme, String link, Clock clock) {
  final uri = Uri.tryParse(link);
  if (uri == null) return null;
  final parameters = _parametersOf(uri);
  final name = parameters['name'];
  final code = _firstOf(parameters, const ['setupcode', 'setup', 'code']);
  if (code != null) {
    if (_parseCode(code, clock) case final code?) {
      return SetupLead(code, name: name);
    }
  }
  final kind = switch (scheme) {
    'openclaw' => MachineKind.openClaw,
    'hermes' => MachineKind.hermes,
    _ => null,
  };
  final secret = _secretIn(parameters);
  final url = _firstOf(parameters, const ['url', 'gatewayurl', 'address']);
  if (url != null) {
    return _addressIn(url, secret: secret, kind: kind, name: name);
  }
  final host = parameters['host'];
  if (host == null || !isHostName(host)) return null;
  final port = parameters['port'];
  final number = port == null ? null : int.tryParse(port);
  if (port != null && !isPort(number)) return null;
  return AddressLead(
    host: host.toLowerCase(),
    port: number,
    isEncrypted: switch (parameters['tls']?.toLowerCase()) {
      '1' || 'true' => true,
      '0' || 'false' => false,
      _ => null,
    },
    secret: secret,
    kind: kind,
    name: name,
  );
}

/// The address in a parameter of a link, with or without a scheme.
AddressLead? _addressIn(
  String text, {
  String? secret,
  MachineKind? kind,
  String? name,
}) {
  final hasScheme = text.contains('://');
  final uri = Uri.tryParse(hasScheme ? text : 'any://$text');
  if (uri == null || uri.userInfo.isNotEmpty) return null;
  return _addressOf(
    uri,
    secret: secret ?? _secretIn(_parametersOf(uri)),
    kind: kind,
    name: name,
  );
}

AddressLead? _addressOf(
  Uri uri, {
  String? secret,
  MachineKind? kind,
  String? name,
}) {
  if (!isHostName(uri.host)) return null;
  final port = uri.hasPort ? uri.port : null;
  if (port != null && !isPort(port)) return null;
  final bool? isEncrypted;
  switch (uri.scheme) {
    case 'https' || 'wss':
      isEncrypted = true;
    case 'http' || 'ws':
      isEncrypted = false;
    case 'any':
      isEncrypted = null;
    default:
      return null;
  }
  return AddressLead(
    host: uri.host,
    port: port,
    isEncrypted: isEncrypted,
    path: _pathOf(uri),
    secret: secret,
    kind: kind,
    name: name,
  );
}

String _pathOf(Uri uri) {
  var path = uri.path;
  if (path.endsWith('/api/ws')) {
    path = path.substring(0, path.length - '/api/ws'.length);
  }
  return path.replaceFirst(RegExp(r'/+$'), '');
}

/// `host`, `host:port`, an IP address: alone, or as a word of a longer text.
AddressLead? _bareLead(String text) {
  final words = text.split(RegExp(r'''[\s<>"'`|,;()]+'''));
  final isAlone = !text.contains(RegExp(r'\s'));
  AddressLead? second;
  for (final word in words.take(2000)) {
    final lead = _wordLead(_trimEnd(word), isAlone: isAlone);
    if (lead == null) continue;
    final found = AddressLead(
      host: lead.host,
      port: lead.port,
      path: lead.path,
      secret: lead.secret ?? _labelledSecret(text.replaceFirst(word, ' ')),
    );
    // "example.com" can be anything; a port or an IP address cannot.
    final isSure =
        lead.port != null ||
        InternetAddress.tryParse(lead.host) != null ||
        RegExp(r'\.(local|lan|ts\.net|home\.arpa)$').hasMatch(lead.host);
    if (isSure && !isLoopbackHost(lead.host)) return found;
    second ??= found;
  }
  return second;
}

AddressLead? _wordLead(String word, {required bool isAlone}) {
  if (word.isEmpty || word.contains('@') || word.contains('://')) return null;
  // Damaged setup codes and other tokens can look like the name of a computer.
  if (word.startsWith('eyJ')) return null;
  // An IPv6 address without the brackets.
  if (InternetAddress.tryParse(word)?.type == InternetAddressType.IPv6) {
    return AddressLead(host: word.toLowerCase());
  }
  final lead = _addressIn(word);
  if (lead == null || isAlone) return lead;
  final isAddress =
      InternetAddress.tryParse(lead.host) != null ||
      (lead.port != null && lead.host == 'localhost') ||
      RegExp(r'^[a-z0-9-]+(\.[a-z0-9-]+)*\.[a-z]{2,}$').hasMatch(lead.host);
  return isAddress ? lead : null;
}

/// A key next to the address, as in "Token: …".
String? _labelledSecret(String text) =>
    RegExp(
      r'''\b(?:token|(?:access|api|session|secret)?[ _-]?key|password)\s*'''
      r'''(?:is\b|[:=])\s*["'`]?([^\s"'`<>]{6,512})''',
      caseSensitive: false,
    ).firstMatch(text)?[1] ??
    // The keys of this app have a form of their own.
    RegExp(r'\bfcgw_[A-Za-z0-9_-]{20,}').stringMatch(text);
