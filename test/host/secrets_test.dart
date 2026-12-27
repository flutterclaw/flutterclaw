import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/host/secrets/phone_secrets.dart';
import 'package:flutterclaw/host/secrets/secret_vault.dart';

void main() {
  late FakeVault vault;
  late List<Duration> pauses;
  late PhoneSecrets secrets;

  setUp(() {
    vault = FakeVault();
    pauses = [];
    secrets = PhoneSecrets(vault, pause: (time) async => pauses.add(time));
  });

  const locked = VaultException(VaultFault.unavailable, 'Keychain -25308');
  const allLost = VaultException(VaultFault.allLost, 'code');
  const valueLost = VaultException(VaultFault.valueLost, 'code');

  test('keeps values under the name they are given', () async {
    await secrets.write('secret_profile_anthropic', 'value');
    expect(vault.values, {'secret_profile_anthropic': 'value'});
    expect(await secrets.read('secret_profile_anthropic'), 'value');
    await secrets.delete('secret_profile_anthropic');
    expect(await secrets.read('secret_profile_anthropic'), isNull);
    expect(pauses, isEmpty);
  });

  testWidgets('one that never answers holds nobody up for ever', (
    tester,
  ) async {
    // Made here, so that it waits with the clock of this test.
    final secrets = PhoneSecrets(vault, pause: (_) async {});
    vault.gate = Completer();
    Object? trouble;
    unawaited(
      secrets
          .read('a')
          .then<void>((_) {}, onError: (Object error) => trouble = error),
    );
    await tester.pump();
    await tester.pump(PhoneSecrets.limit);
    await tester.pump();
    expect(trouble, isA<SecretsUnavailable>());
    vault.gate = null;
    await secrets.write('a', 'value');
    expect(vault.values, {'a': 'value'});
  });

  test('a hiccup is waited for', () async {
    vault
      ..values['a'] = 'value'
      ..faults.addAll([locked, valueLost]);
    expect(await secrets.read('a'), 'value');
    expect(pauses, hasLength(2));
    expect(vault.values, {'a': 'value'});
  });

  test('a locked phone is not a missing secret', () async {
    vault
      ..values['a'] = 'value'
      ..faults.addAll([locked, locked, locked]);
    await expectLater(secrets.read('a'), throwsA(isA<SecretsUnavailable>()));
    expect(await secrets.read('a'), 'value');
    vault.faults.addAll([locked, locked, locked]);
    await expectLater(
      secrets.write('a', 'next'),
      throwsA(isA<SecretsUnavailable>()),
    );
    expect(vault.values, {'a': 'value'});
    expect(vault.fresh, 0);
  });

  test('a secret that is lost reads as missing, and can be written', () async {
    vault.lasting = allLost;
    expect(await secrets.read('a'), isNull);
    vault.values['old'] = 'unreadable';
    await secrets.write('a', 'next');
    expect(vault.fresh, 1);
    expect(vault.values, {'a': 'next'});
  });

  test('a delete also gets past a damaged vault', () async {
    vault
      ..lasting = allLost
      ..values['a'] = 'unreadable';
    await secrets.delete('a');
    expect(vault.values, isEmpty);
  });

  test('a write that is repeated does not undo a later one', () async {
    vault.faults.add(locked);
    final waiting = Completer<void>();
    secrets = PhoneSecrets(vault, pause: (_) => waiting.future);
    final first = secrets.write('a', '1');
    final second = secrets.write('a', '2');
    await pumpEventQueue();
    expect(vault.values, isEmpty);
    waiting.complete();
    await Future.wait([first, second]);
    expect(vault.values, {'a': '2'});
  });

  test('refuses what would damage the file or fill it', () {
    for (final name in ['', 'a\u0000b', 'a\nb', '\uD800', 'x' * 513]) {
      expect(() => secrets.read(name), throwsArgumentError);
    }
    expect(
      () => secrets.write('a', 'x' * (PhoneSecrets.maxValueBytes + 1)),
      throwsArgumentError,
    );
    expect(secrets.write('machine.x/ü 😀', 'fine'), completes);
  });

  group('the plugin', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late List<MethodCall> calls;
    Object? Function(MethodCall call) answer = (_) => null;

    setUp(() {
      calls = [];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return answer(call);
      });
    });
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Map<Object?, Object?> optionsOf(MethodCall call) =>
        (call.arguments as Map)['options'] as Map;

    test('on Android nothing is deleted behind our back', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const vault = PluginVault();
      answer = (_) => 'value';
      expect(await vault.read('a'), 'value');
      answer = (_) => null;
      await vault.write('a', 'value');
      await vault.write('a', 'value', startsOver: true);
      await vault.delete('a');
      expect(
        [for (final call in calls) call.method],
        [
          'read', 'write', 'write', 'delete', //
        ],
      );
      expect(
        [for (final call in calls) optionsOf(call)['resetOnError']],
        [
          'false', 'false', 'true', 'false', //
        ],
      );
      expect((calls[1].arguments as Map)['key'], 'a');
      expect((calls[1].arguments as Map)['value'], 'value');
      debugDefaultTargetPlatformOverride = null;
    });

    test('on iOS values can be read while the phone is locked', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await const PluginVault().write('a', 'value');
      expect(
        optionsOf(calls.single)['accessibility'],
        'first_unlock_this_device',
      );
      expect(optionsOf(calls.single)['synchronizable'], 'false');
      debugDefaultTargetPlatformOverride = null;
    });

    Future<VaultException> failure(PlatformException error) async {
      answer = (_) => throw error;
      try {
        await const PluginVault().read('a');
      } on VaultException catch (error) {
        return error;
      }
      fail('Nothing was thrown');
    }

    test('tells a lost key from a phone that is locked', () async {
      final lost = await failure(
        PlatformException(
          code: 'Exception encountered',
          message:
              'Key mismatch after algorithm change (BadPadding). Enable '
              'migrateOnAlgorithmChange=true to preserve data, or '
              'resetOnError=true to delete.',
        ),
      );
      expect(lost.fault, VaultFault.allLost);
      final value = await failure(
        PlatformException(
          code: 'Exception encountered',
          message: 'null',
          details:
              'java.lang.Exception: x\n'
              'Caused by: javax.crypto.AEADBadTagException\n\tat android…',
        ),
      );
      expect(value.fault, VaultFault.valueLost);
      final locked = await failure(
        PlatformException(
          code: 'Unexpected security result code',
          message: 'User interaction is not allowed.',
          details: -25308,
        ),
      );
      expect(locked.fault, VaultFault.unavailable);
      expect(locked.detail, 'Keychain -25308');
      final keystore = await failure(
        PlatformException(
          code: 'Exception encountered',
          details: 'android.security.KeyStoreException: System error',
        ),
      );
      expect(keystore.fault, VaultFault.unavailable);
    });
  });
}

final class FakeVault implements SecretVault {
  final Map<String, String> values = {};

  /// Thrown by the next calls, one each.
  final List<VaultException> faults = [];

  /// Thrown by every call that does not start over.
  VaultException? lasting;

  /// How often everything was deleted.
  int fresh = 0;

  /// Calls wait for it.
  Completer<void>? gate;

  Future<void> _check({bool startsOver = false}) async {
    await gate?.future;
    await Future<void>.value();
    if (faults.isNotEmpty) throw faults.removeAt(0);
    if (lasting == null) return;
    if (!startsOver) throw lasting!;
    lasting = null;
    fresh++;
    values.clear();
  }

  @override
  Future<String?> read(String key) async {
    await _check();
    return values[key];
  }

  @override
  Future<void> write(
    String key,
    String value, {
    bool startsOver = false,
  }) async {
    await _check(startsOver: startsOver);
    values[key] = value;
  }

  @override
  Future<void> delete(String key, {bool startsOver = false}) async {
    await _check(startsOver: startsOver);
    values.remove(key);
  }
}
