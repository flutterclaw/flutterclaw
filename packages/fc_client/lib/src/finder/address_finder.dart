import 'dart:async';
import 'dart:io' show InternetAddress, NetworkInterface;

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../api/fleet.dart';
import '../api/machine.dart';
import '../api/trouble.dart';
import 'dial.dart';
import 'known_ports.dart';
import 'network_area.dart';
import 'pasted_text.dart';
import 'probe.dart';

final Logger _log = Logger('fc.client.finder');

/// Every address of this phone.
Future<List<InternetAddress>> ownAddresses() async => [
  for (final interface in await NetworkInterface.list(includeLinkLocal: true))
    ...interface.addresses,
];

/// Turns what somebody typed, pasted or scanned into a machine to sign in to.
///
/// All likely addresses are asked at once. None of them gets a key: that is
/// only sent by the sign-in, to the address that was recognized.
final class AddressFinder {
  AddressFinder({
    required String userAgent,
    this._clock = const SystemClock(),
    this._knownPorts = const [443, ...hermesPorts, openClawPort, hermesApiPort],
    this._patience = const Duration(milliseconds: 500),
    bool Function(InternetAddress address) isPrivate = isPrivateAddress,
    this._ownPorts = _noPorts,
    this._ownAddresses = ownAddresses,
    Duration connectLimit = const Duration(seconds: 5),
    Duration answerLimit = const Duration(seconds: 5),
  }) : _probe = Probe(
         Dialer(
           userAgent: userAgent,
           connectLimit: connectLimit,
           answerLimit: answerLimit,
         ),
         isPrivate: isPrivate,
       );

  final Clock _clock;

  /// Where the gateways of this phone listen at the moment.
  final Set<int> Function() _ownPorts;
  final Future<List<InternetAddress>> Function() _ownAddresses;
  final Probe _probe;

  /// Tried when the input has no port. The first is for encryption only, and
  /// has port 80 as its counterpart.
  final List<int> _knownPorts;

  /// How long a better address may take when a good one has answered.
  final Duration _patience;

  /// Whether the gateway at [address] has the certificate [fingerprint]. Nothing
  /// is said to it.
  Future<bool> isPinnedAt(Uri address, String fingerprint) async =>
      await _probe.openClaw(
        address.replace(scheme: 'https'),
        fingerprint: fingerprint,
      ) is OpenClawFinding;

  /// Throws a [Trouble].
  Future<FoundMachine> identify(String input, {bool isOnline = true}) async {
    final lead = readPastedText(input, clock: _clock);
    try {
      return switch (lead) {
        SetupLead() => await _bySetupCode(lead, isOnline: isOnline),
        AddressLead() => await _byAddress(lead, isOnline: isOnline),
      };
    } on Trouble catch (trouble) {
      _log.info('No machine found: ${trouble.kind.name}');
      rethrow;
    }
  }

  Future<FoundMachine> _bySetupCode(
    SetupLead lead, {
    required bool isOnline,
  }) async {
    final code = lead.code;
    final bases = [
      for (final address in code.addresses)
        // Without encryption a stranger could take the code.
        if (address.isSafe && (isOnline || address.isLoopback))
          _baseOf(
            isEncrypted: address.isEncrypted,
            host: address.uri.host,
            port: address.uri.port,
            path: address.uri.path,
          ),
    ];
    if (bases.isEmpty) throw const Trouble(TroubleKind.offline);
    final (base, _) = await _first(
      bases,
      (base) => _probe.openClaw(base, fingerprint: code.tlsFingerprint),
    );
    return FoundMachine(
      kind: MachineKind.openClaw,
      address: addressOf(base, MachineKind.openClaw),
      name: lead.name ?? base.host,
      ways: const [SignInWay.setupCode],
      secret: code.encode(),
      isEncrypted: base.scheme == 'https',
    );
  }

  Future<FoundMachine> _byAddress(
    AddressLead lead, {
    required bool isOnline,
  }) async {
    if (!isOnline && !isLoopbackHost(lead.host)) {
      throw const Trouble(TroubleKind.offline);
    }
    final Uri base;
    final Finding finding;
    try {
      (base, finding) = await _first(_candidates(lead), _probe.look);
    } on Trouble catch (trouble) {
      throw await _nearby(lead, trouble) ?? trouble;
    }
    await _refuseThisPhone(base);
    final isEncrypted = base.scheme == 'https';
    switch (finding) {
      case HermesFinding():
        final hasBrowser = finding.requiresSignIn && finding.hasBrowserSignIn;
        return FoundMachine(
          kind: MachineKind.hermes,
          address: addressOf(base, MachineKind.hermes),
          name: lead.name ?? base.host,
          version: finding.version,
          ways: [
            if (lead.secret != null) SignInWay.key,
            if (hasBrowser) SignInWay.browser,
            if (lead.secret == null) SignInWay.key,
          ],
          secret: lead.secret,
          isEncrypted: isEncrypted,
        );
      case OpenClawFinding():
        return FoundMachine(
          kind: MachineKind.openClaw,
          address: addressOf(base, MachineKind.openClaw),
          name: lead.name ?? base.host,
          ways: const [SignInWay.key, SignInWay.approval],
          secret: lead.secret,
          isEncrypted: isEncrypted,
        );
      case NothingFound(:final trouble):
        throw trouble;
    }
  }

  /// Only a gateway of this very installation is refused. The app on another
  /// phone, or its program on a computer, can be behind a loopback address too.
  Future<void> _refuseThisPhone(Uri base) async {
    if (_ownPorts().contains(base.port) &&
        await isAmong(base.host, await _here())) {
      throw const Trouble(TroubleKind.thisPhone);
    }
  }

  Future<List<InternetAddress>> _here() async {
    try {
      return await _ownAddresses();
    } on Exception {
      return const [];
    }
  }

  static Set<int> _noPorts() => const {};

  /// Whether [host] is this phone, which has the [addresses].
  static Future<bool> isAmong(
    String host,
    List<InternetAddress> addresses,
  ) async {
    if (isLoopbackHost(host)) return true;
    final plain = Uri.decodeComponent(host).split('%').first;
    try {
      final typed = InternetAddress.tryParse(plain);
      final there = typed == null
          ? await InternetAddress.lookup(plain)
          : [typed];
      final here = {for (final address in addresses) _plain(address)};
      return there.any((address) => here.contains(_plain(address)));
    } on Exception {
      return false;
    }
  }

  /// Without the network interface that the address of a link has behind it.
  static String _plain(InternetAddress address) =>
      address.address.split('%').first;

  /// Addresses that fit the input, the best first: as it was typed before the
  /// root of the server, and encrypted before not encrypted.
  List<Uri> _candidates(AddressLead lead) => [
    for (final port in lead.port == null ? _knownPorts : [lead.port!])
      for (final path in {lead.path, ''})
        for (final isEncrypted in [true, if (lead.isEncrypted != true) false])
          _baseOf(
            isEncrypted: isEncrypted,
            host: lead.host,
            port: port == 443 && !isEncrypted && lead.port == null ? 80 : port,
            path: path,
          ),
  ];

  static Uri _baseOf({
    required bool isEncrypted,
    required String host,
    required int port,
    required String path,
  }) => Uri(
    scheme: isEncrypted ? 'https' : 'http',
    host: host,
    port: port,
    path: path,
  );

  /// The best of [bases] where [look] finds something. Throws the [Trouble]
  /// that says most if there is nothing anywhere.
  Future<(Uri, Finding)> _first(
    List<Uri> bases,
    Future<Finding> Function(Uri base) look,
  ) {
    final result = Completer<(Uri, Finding)>();
    final findings = List<Finding?>.filled(bases.length, null);
    Timer? patience;
    void decide({bool isLate = false}) {
      if (result.isCompleted) return;
      final best = findings.indexWhere(
        (finding) => finding is HermesFinding || finding is OpenClawFinding,
      );
      if (best >= 0) {
        final isBest = !findings.take(best).contains(null);
        if (isBest || isLate) {
          patience?.cancel();
          result.complete((bases[best], findings[best]!));
        } else {
          patience ??= Timer(_patience, () => decide(isLate: true));
        }
      } else if (!findings.contains(null)) {
        result.completeError(_mostTelling(findings.cast<NothingFound>()));
      }
    }

    for (final (index, base) in bases.indexed) {
      unawaited(
        look(base).then(
          (finding) {
            findings[index] = finding;
            decide();
          },
          onError: (Object error, StackTrace stack) {
            _log.severe('Cannot look: ${error.runtimeType}', null, stack);
            findings[index] = NothingFound(
              Trouble(TroubleKind.broken, detail: '${error.runtimeType}'),
              Clue.silence,
            );
            decide();
          },
        ),
      );
    }
    return result.future;
  }

  static Trouble _mostTelling(List<NothingFound> findings) {
    return findings
        .reduce((a, b) => b.weight.index > a.weight.index ? b : a)
        .trouble;
  }

  /// The machine at another port, or without the encryption that was asked for:
  /// not taken without asking, because the user said something else.
  Future<Trouble?> _nearby(AddressLead lead, Trouble trouble) async {
    final isAlmost = switch (trouble.kind) {
      // The API server of Hermes does not know where the rest of it listens.
      TroubleKind.wrongPort => true,
      TroubleKind.refused ||
      TroubleKind.notAGateway ||
      TroubleKind.timeout => trouble.suggestion == null,
      _ => false,
    };
    if (!isAlmost) return null;
    final samePort = lead.isEncrypted == true && lead.port != null
        ? [
            _baseOf(
              isEncrypted: false,
              host: lead.host,
              port: lead.port!,
              path: lead.path,
            ),
          ]
        : const <Uri>[];
    final others = [
      if (lead.port != null || lead.isEncrypted == true)
        for (final port in _knownPorts)
          if (port != lead.port)
            // Without a port, encryption was tried everywhere already.
            for (final isEncrypted in [if (lead.port != null) true, false])
              _baseOf(
                isEncrypted: isEncrypted,
                host: lead.host,
                port: port == 443 && !isEncrypted ? 80 : port,
                path: '',
              ),
    ];
    final bases = [...samePort, ...others];
    if (bases.isEmpty) return null;
    try {
      final (base, finding) = await _first(bases, _probe.look);
      final kind = finding is HermesFinding
          ? MachineKind.hermes
          : MachineKind.openClaw;
      return Trouble(
        samePort.contains(base)
            ? TroubleKind.notEncrypted
            : TroubleKind.wrongPort,
        detail: trouble.detail,
        suggestion: addressOf(base, kind),
      );
    } on Trouble {
      return null;
    }
  }
}
