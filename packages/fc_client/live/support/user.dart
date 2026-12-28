import 'dart:async';
import 'dart:io';

import 'package:fc_client/fc_client.dart';
import 'package:fc_core/fc_core.dart' show redactSecrets;

import '../../../fc_hermes/live/support/lab.dart';

/// Somebody with the app, which has no agent of its own here.
final class User {
  User({Loans? loans}) : directory = Directory.systemTemp.createTempSync('fc') {
    fleet = LocalFleet(
      paths: ClientPaths(directory: directory.path),
      factories: {MachineKind.hermes: HermesMachine.remote},
      keyStore: _Keys(),
      deviceName: 'Test phone',
      appVersion: '2.0.0',
      isAndroid: true,
      loans: loans,
    )..isForeground = true;
  }

  /// Runs [body] with the machine of the lab, signed in with its key.
  static Future<void> withMachine(
    Future<void> Function(User user, Machine machine) body, {
    String address = Lab.openAddress,
    Loans? loans,
  }) async {
    final user = User(loans: loans);
    try {
      final end = await user.signIn(key: Lab.accessKey, address: address);
      if (end is! SignInDone) {
        throw StateError(
          'Not signed in: ${end is SignInFailed ? end.trouble : end}',
        );
      }
      await body(user, end.machine);
    } finally {
      await user.close();
    }
  }

  final Directory directory;
  late final LocalFleet fleet;

  Future<SignInState> signIn({
    required String key,
    String address = Lab.openAddress,
  }) async {
    final found = await fleet.identify(address);
    expect(found.kind == MachineKind.hermes, 'Not Hermes: $found');
    final going = fleet.signIn(found, SignInWay.key, key: key);
    return until(
      'the sign-in ends',
      going.state,
      (state) => state is SignInDone || state is SignInFailed,
    );
  }

  Future<T> until<T>(
    String what,
    Live<T> live,
    bool Function(T value) test, {
    Duration limit = const Duration(seconds: 60),
  }) async {
    if (test(live.value)) return live.value;
    return live.changes
        .firstWhere(test)
        .timeout(
          limit,
          onTimeout: () => throw TimeoutException(
            'Not seen: $what. ${redactSecrets(_told(live.value))}',
          ),
        );
  }

  /// Waits for the end of the turn that answers the last message.
  Future<void> answered(ChatHandle chat) async {
    await until('an answer', chat.timeline, (timeline) {
      final asked = timeline.items.lastIndexWhere((it) => it is UserMessage);
      return timeline.items
          .skip(asked + 1)
          .any((item) => item is AgentReply && !item.isLive);
    });
    await until('the end', chat.details, (details) => !details.isRunning);
  }

  bool isUsingTool(ChatHandle chat) => chat.timeline.value.items
      .whereType<Work>()
      .expand((work) => work.entries.whereType<ToolStep>())
      .any((step) => step.state == StepState.running);

  ToolStep lastStep(ChatHandle chat) => chat.timeline.value.items
      .whereType<Work>()
      .expand((work) => work.entries.whereType<ToolStep>())
      .last;

  static String _told(Object? value) => switch (value) {
    Timeline(:final items) =>
      items
          .map(
            (item) => switch (item) {
              UserMessage(:final text, :final send) =>
                '$text ${send.runtimeType}',
              AgentReply(:final text, :final isLive) => '$text live: $isLive',
              ChatFailure(:final kind, :final detail) => '${kind.name} $detail',
              _ => '${item.runtimeType}',
            },
          )
          .join(' | '),
    LinkWaiting(:final trouble) || LinkBlocked(:final trouble) => '$trouble',
    _ => '$value',
  };

  Future<void> close() async {
    await fleet.close();
    directory.deleteSync(recursive: true);
  }
}

final class _Keys implements KeyStore {
  final Map<String, String> _kept = {};

  @override
  Future<String?> read(String name) async => _kept[name];

  @override
  Future<void> write(String name, String value) async => _kept[name] = value;

  @override
  Future<void> delete(String name) async => _kept.remove(name);
}
