/// The step by step look at why a server cannot be used.
library;

import 'dart:async';
import 'dart:io';

import 'package:fc_hermes/fc_hermes.dart';

import '../api/fleet.dart';
import '../api/machine.dart';
import '../api/trouble.dart';
import '../finder/dial.dart';
import '../finder/known_ports.dart';
import '../finder/network_area.dart';
import '../finder/probe.dart';
import 'line.dart';

const Duration _patience = Duration(seconds: 6);

/// The look at one server. Without a [remote] it is the server on this phone,
/// which has no network or sign-in to look at. [checkConnection] connects, or
/// throws why not.
Stream<Checkup> examineHermes(
  HermesLine line, {
  required HermesRemote? remote,
  required bool Function() isOnline,
  required Future<void> Function() checkConnection,
  required String userAgent,
  required HttpClient Function() newClient,
}) {
  final address = line.address;
  if (remote == null || address == null) {
    return runCheckup({
      CheckStep.program: () async {
        await HermesServerProbe.read(line.api.client.transport);
      },
      CheckStep.version: checkConnection,
    }, troubleFor: line.troubleOf);
  }
  return runCheckup({
    CheckStep.network: () async {
      if (!isOnline() && !address.isLoopback) {
        throw const Trouble(TroubleKind.offline);
      }
    },
    CheckStep.address: () => checkAddress(address, userAgent: userAgent),
    CheckStep.encryption: () => checkEncryption(address),
    CheckStep.program: () async {
      final requester = IoRequester(
        address,
        userAgent: userAgent,
        client: newClient(),
      );
      try {
        await HermesServerProbe.read(requester);
      } finally {
        requester.close();
      }
    },
    CheckStep.signIn: () async {
      if (await remote.authenticator.credentials == null) {
        throw const HermesFailure(HermesFailureKind.signInNeeded);
      }
      try {
        await line.read('/api/profiles/sessions', query: {'limit': 1});
      } on HermesUnsupported {
        // Older servers have no list to try; the socket will tell.
      }
    },
    CheckStep.version: checkConnection,
  }, troubleFor: line.troubleOf);
}

/// Runs [checks] in the order of [CheckStep] and reports after each. A step
/// without a check is skipped, and so is every step after the first that fails.
///
/// A check throws what is wrong: a [Trouble], or anything [troubleFor] knows.
Stream<Checkup> runCheckup(
  Map<CheckStep, Future<void> Function()> checks, {
  required Trouble Function(Object error) troubleFor,
}) async* {
  final steps = {
    for (final step in CheckStep.values)
      step: checks.containsKey(step)
          ? CheckResult.pending
          : CheckResult.skipped,
  };
  Trouble? problem;
  yield Checkup(steps: Map.unmodifiable(steps));
  for (final step in CheckStep.values) {
    final check = checks[step];
    if (check == null) continue;
    if (problem != null) {
      steps[step] = CheckResult.skipped;
      continue;
    }
    try {
      await check();
      steps[step] = CheckResult.ok;
    } on Object catch (error) {
      steps[step] = CheckResult.failed;
      problem = troubleFor(error);
    }
    yield Checkup(steps: Map.unmodifiable(steps), problem: problem);
  }
  yield Checkup(steps: Map.unmodifiable(steps), problem: problem, isDone: true);
}

/// The name resolves and something accepts a connection on the port. If
/// nothing does, the other usual port of Hermes is looked at.
Future<void> checkAddress(
  GatewayAddress address, {
  required String userAgent,
  List<int> ports = hermesPorts,
}) async {
  try {
    await _connect(address);
  } on Exception catch (error) {
    final trouble = Probe.failureOf(error).trouble;
    if (trouble.kind != TroubleKind.refused) throw trouble;
    final probe = Probe(
      Dialer(
        userAgent: userAgent,
        connectLimit: _patience,
        answerLimit: _patience,
      ),
    );
    for (final port in ports) {
      if (port == address.base.port) continue;
      final other = address.base.replace(port: port);
      if (await probe.look(other) is HermesFinding) {
        throw Trouble(
          TroubleKind.wrongPort,
          detail: trouble.detail,
          suggestion: addressOf(other, MachineKind.hermes),
        );
      }
    }
    throw trouble;
  }
}

/// The certificate holds, or nothing has to be encrypted because the server is
/// on a private network.
Future<void> checkEncryption(GatewayAddress address) async {
  try {
    if (!address.isEncrypted && !isPrivateAddress(await _connect(address))) {
      throw const Trouble(
        TroubleKind.notEncrypted,
        detail: 'Others on the way can read what is sent',
      );
    }
    if (address.isEncrypted) {
      final socket = await SecureSocket.connect(
        address.base.host,
        address.base.port,
        timeout: _patience,
      );
      socket.destroy();
    }
  } on Trouble {
    rethrow;
  } on Exception catch (error) {
    throw Probe.failureOf(error).trouble;
  }
}

/// Connects without saying anything and returns who accepted it.
Future<InternetAddress> _connect(GatewayAddress address) async {
  final socket = await Socket.connect(
    address.base.host,
    address.base.port,
    timeout: _patience,
  );
  final remote = socket.remoteAddress;
  socket.destroy();
  return remote;
}
