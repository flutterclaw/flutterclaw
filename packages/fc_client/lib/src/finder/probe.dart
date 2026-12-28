import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart' show GatewayAddress;
import 'package:meta/meta.dart';

import '../api/machine.dart';
import '../api/trouble.dart';
import 'dial.dart';
import 'known_ports.dart';
import 'network_area.dart';

/// What is at one address.
@immutable
sealed class Finding {
  const Finding();
}

final class HermesFinding extends Finding {
  const HermesFinding({
    required this.version,
    required this.requiresSignIn,
    required this.hasBrowserSignIn,
    this.isThisApp = false,
  });

  final String? version;
  final bool requiresSignIn;
  final bool hasBrowserSignIn;

  /// Whether the server is this app, on this phone or on another one.
  final bool isThisApp;
}

final class OpenClawFinding extends Finding {
  const OpenClawFinding();
}

final class NothingFound extends Finding {
  const NothingFound(this.trouble, this.weight);

  final Trouble trouble;

  /// How much the trouble tells, compared to that of other addresses.
  final Clue weight;
}

/// The more a failure says about what the user has to do, the later it comes.
enum Clue {
  silence,
  noName,
  refused,

  /// It does not speak TLS, or not HTTP.
  otherLanguage,

  /// It speaks, but is not what is looked for.
  stranger,

  /// Something in between, or it is not ready.
  reluctant,
  untrusted,

  /// It was recognized, and one thing is wrong.
  recognized,
}

/// Looks at one address at a time.
final class Probe {
  const Probe(this._dialer, {this._isPrivate = isPrivateAddress});

  final Dialer _dialer;
  final bool Function(InternetAddress address) _isPrivate;

  /// [base] has a scheme of `http` or `https`, a port, and no slash at the end.
  Future<Finding> look(Uri base) async {
    final Answer status;
    try {
      status = await _dialer.get(base.replace(path: '${base.path}/api/status'));
    } on Exception catch (error) {
      return failureOf(error);
    }
    final json = status.json;
    if (status.status == 200 &&
        json?.str('version') != null &&
        json?.boolean('auth_required') != null) {
      return _isOpen(base, status.remote)
          ? _openNetwork
          : HermesFinding(
              version: json!.text('version'),
              requiresSignIn: json.flag('auth_required'),
              hasBrowserSignIn: json
                  .strings('auth_flows')
                  .contains('native_pkce'),
              isThisApp: json.strings('auth_providers').contains('flutterclaw'),
            );
    }
    final (challenge, health) = await (openClaw(base), _health(base)).wait;
    final isGateway = switch (challenge) {
      NothingFound(:final weight) => weight == Clue.recognized,
      _ => true,
    };
    if (isGateway) return challenge;
    return health ?? _stranger(status, base);
  }

  /// Whether an OpenClaw gateway greets at [base].
  Future<Finding> openClaw(Uri base, {String? fingerprint}) async {
    try {
      final url = base.path.isEmpty ? base.replace(path: '/') : base;
      final isPinned = fingerprint != null && base.scheme == 'https';
      final first = isPinned
          ? (text: await _dialer.firstMessageOf(url, fingerprint), remote: null)
          : await _dialer.firstMessage(url);
      if (tryDecodeJsonObject(first?.text)?.str('event') !=
          'connect.challenge') {
        return _strangerHere;
      }
      if (_isOpen(base, first!.remote)) return _openNetwork;
      return _refuses(base) ? _needsEncryption(base, first.remote) : _greeting;
    } on Exception catch (error) {
      return failureOf(error);
    }
  }

  static const OpenClawFinding _greeting = OpenClawFinding();

  /// Something that says of itself what it is, but is not what is needed.
  Future<NothingFound?> _health(Uri base) async {
    final JsonMap? json;
    try {
      final answer = await _dialer.get(
        base.replace(path: '${base.path}/health'),
      );
      json = answer.json;
    } on Exception {
      return null;
    }
    if (json?.str('platform') == 'hermes-agent') {
      return NothingFound(
        Trouble(
          TroubleKind.wrongPort,
          detail: 'This is the API server of Hermes',
          suggestion: '${base.replace(port: hermesPorts.first, path: '')}',
        ),
        Clue.recognized,
      );
    }
    if (json?.boolean('ok') != null && json?.str('status') == 'live') {
      return const NothingFound(
        Trouble(
          TroubleKind.notReady,
          detail: 'The gateway is there but accepts no connection',
        ),
        Clue.recognized,
      );
    }
    return null;
  }

  static NothingFound _stranger(Answer answer, Uri base) {
    final status = answer.status;
    NothingFound of(TroubleKind kind, Clue weight, {String? suggestion}) =>
        NothingFound(
          Trouble(kind, detail: 'HTTP $status', suggestion: suggestion),
          weight,
        );
    if (status == 400 && answer.text.contains('Invalid Host header')) {
      return const NothingFound(
        Trouble(
          TroubleKind.notAllowed,
          detail: 'The server does not accept this name for itself',
        ),
        Clue.recognized,
      );
    }
    return switch (status) {
      401 || 403 || 407 => of(TroubleKind.notAllowed, Clue.reluctant),
      429 => of(TroubleKind.busy, Clue.reluctant),
      408 || >= 500 => of(TroubleKind.notReady, Clue.reluctant),
      >= 300 && < 400 => of(
        TroubleKind.notAGateway,
        Clue.stranger,
        suggestion: _movedTo(answer, base),
      ),
      _ => of(TroubleKind.notAGateway, Clue.stranger),
    };
  }

  /// Where the same thing is now. Null for a page that wants a sign-in.
  static String? _movedTo(Answer answer, Uri base) {
    final location = Uri.tryParse(answer.headers['location'] ?? '');
    if (location == null) return null;
    final target = base.resolveUri(location);
    const suffix = '/api/status';
    if (!target.path.endsWith(suffix) ||
        !{'http', 'https'}.contains(target.scheme) ||
        target.host.isEmpty) {
      return null;
    }
    final moved = Uri(
      scheme: target.scheme,
      host: target.host,
      port: target.hasPort ? target.port : null,
      path: target.path.substring(0, target.path.length - suffix.length),
    );
    return moved == base ? null : '$moved';
  }

  /// Whether the traffic would go through the internet for everybody to read.
  bool _isOpen(Uri base, InternetAddress? remote) =>
      base.scheme != 'https' && (remote == null || !_isPrivate(remote));

  static const NothingFound _openNetwork = NothingFound(
    Trouble(
      TroubleKind.notEncrypted,
      detail: 'Unencrypted connection to a public address',
    ),
    Clue.recognized,
  );

  /// The connection to OpenClaw does not accept a public name without
  /// encryption, even if it leads to an address at home.
  static bool _refuses(Uri base) =>
      base.scheme != 'https' && !GatewayAddress.allowsCleartext(base.host);

  static NothingFound _needsEncryption(Uri base, InternetAddress? remote) =>
      NothingFound(
        Trouble(
          TroubleKind.notEncrypted,
          detail: 'OpenClaw wants encryption for this name',
          // The number it leads to is accepted.
          suggestion: remote == null || !isPrivateAddress(remote)
              ? null
              : '${base.replace(scheme: 'ws', host: remote.address)}',
        ),
        Clue.recognized,
      );

  static const NothingFound _strangerHere = NothingFound(
    Trouble(
      TroubleKind.notAGateway,
      detail: 'Neither Hermes nor OpenClaw answers there',
    ),
    Clue.stranger,
  );

  /// | What `dart:io` says                       | Trouble      |
  /// |-------------------------------------------|--------------|
  /// | the name was not found                    | unknownHost  |
  /// | connection refused                        | refused      |
  /// | no network (and not only no IPv6)         | offline      |
  /// | no connection in time, no route, other    | unreachable  |
  /// | connected, but no answer in time          | timeout      |
  /// | the certificate was not accepted          | certificate  |
  /// | it does not speak TLS, or not HTTP        | notAGateway  |
  static NothingFound failureOf(Exception error) {
    NothingFound of(TroubleKind kind, Clue weight, [String? detail]) =>
        NothingFound(Trouble(kind, detail: detail), weight);
    switch (error) {
      case TlsException(:final message, :final osError):
        final said = _short(osError?.message ?? message);
        return _isNoTls.hasMatch('$message $said')
            ? of(TroubleKind.notAGateway, Clue.otherLanguage, said)
            : of(TroubleKind.certificate, Clue.untrusted, said);
      case SocketException(:final message, :final osError, :final address):
        if (message.contains('Failed host lookup')) {
          return of(TroubleKind.unknownHost, Clue.noName);
        }
        final detail = osError?.message;
        return switch (osError?.errorCode) {
          // ECONNREFUSED on Linux and Android, and on Darwin.
          111 || 61 => of(TroubleKind.refused, Clue.refused, detail),
          // ENETUNREACH. Having no IPv6 is normal.
          101 || 51 when address?.type != InternetAddressType.IPv6 => of(
            TroubleKind.offline,
            Clue.silence,
            detail,
          ),
          _ => of(TroubleKind.unreachable, Clue.silence, detail),
        };
      case TimeoutException():
        return of(TroubleKind.timeout, Clue.stranger);
      case HttpException() || WebSocketException() || FormatException():
        return of(
          TroubleKind.notAGateway,
          Clue.otherLanguage,
          'The answer is not HTTP',
        );
      default:
        return of(TroubleKind.broken, Clue.stranger, '${error.runtimeType}');
    }
  }

  static final RegExp _isNoTls = RegExp(
    'WRONG_VERSION_NUMBER|HTTP_REQUEST|terminated during handshake',
  );

  static String _short(String text) =>
      text.trim().replaceAll(RegExp(r'\s*\(\w+\.cc:\d+\)'), '');
}

/// [base] as the code for machines of [kind] writes it.
String addressOf(Uri base, MachineKind kind) {
  final scheme = switch ((kind, base.scheme)) {
    (MachineKind.openClaw, 'https') => 'wss',
    (MachineKind.openClaw, _) => 'ws',
    (_, final scheme) => scheme,
  };
  final host = base.host.contains(':') ? '[${base.host}]' : base.host;
  // Always with the port, because each program has another usual one.
  return '$scheme://$host:${base.port}${base.path}';
}
