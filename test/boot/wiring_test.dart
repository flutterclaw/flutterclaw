import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart' show CancelToken;
import 'package:fc_native/fc_native.dart' show NativeWakeReason, Woken;
import 'package:fc_phone/fc_phone.dart' show LendingStore, PhoneApp;
import 'package:fc_runtime/fc_runtime.dart'
    show HostToolCall, Principal, ToolContext, ToolResult;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/navigation/cover.dart';
import 'package:flutterclaw/app/navigation/spot.dart';
import 'package:flutterclaw/boot/core/old_keychain.dart';
import 'package:flutterclaw/device/web/kept_sign_ins.dart';
import 'package:flutterclaw/device/web/old_sign_ins.dart';
import 'package:flutterclaw/local/node/node_media.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../local/support.dart' show Agent, obedientModel;
import '../support/old_profiles.dart';
import 'support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('version 1 moves in, with its keys and its gateway', () async {
    final phone = AppPhone(llm: obedientModel);
    final old = Directory(phone.paths.oldVersion)..createSync(recursive: true);
    File('${old.path}/config.json').writeAsStringSync(
      jsonEncode({
        'agent_profiles': [
          {'id': 'a1', 'name': 'Lobster', 'is_default': true},
        ],
        'gateway': {
          'auto_start': false,
          'token': r'{"$ref": "secrets/gateway_token"}',
        },
      }),
    );
    phone.vault.values['secret_gateway_token'] = 'token-of-the-old-gateway';
    await phone.open();
    final ready = phone.core.phone.state.value as PhoneReady;
    expect(ready.movedIn!.counts.agents, greaterThan(0));
    expect(phone.core.phone.agents.all.value.first.name, 'Lobster');
    expect(
      phone.core.phone.connections.clients.value.single.label,
      'Version 1',
    );
    // Until the user says so.
    expect(phone.deletedOldSecrets, 0);
    await phone.core.phone.storage.deleteOldVersion();
    expect(phone.deletedOldSecrets, 1);
    expect(old.existsSync(), isFalse);
  });

  test('Linux of version 1 is noticed where it was', () async {
    final without = AppPhone(llm: obedientModel);
    await without.open();
    expect(without.core.services.facts.hasOldLinux, isFalse);
    final phone = AppPhone(llm: obedientModel);
    Directory('${phone.paths.support}/sandbox/rootfs')
        .createSync(recursive: true);
    await phone.open();
    expect(phone.core.services.facts.hasOldLinux, isTrue);
  });

  test('the page about other apps opens for an agent that needs it', () async {
    final phone = AppPhone(llm: obedientModel);
    await phone.open();
    phone.setting.explainScreen();
    expect(
      phone.core.navigator.place.covers.last,
      const SettingsCover([OtherAppsSpot()]),
    );
  });

  test('the agents have the tools of the phone', () async {
    final phone = AppPhone(llm: obedientModel);
    await phone.open();
    final tools = await phone.core.phone.there(
      (node) => [
        for (final tool in node.runtime.tools.toolsOf('default'))
          tool.descriptor.name,
      ],
    );
    expect(
      tools,
      containsAll([
        'calendar',
        'compose',
        'browser_act',
        'browser_download',
        'browser_sign_ins',
        'screen',
        'pdf',
      ]),
    );
  });

  test('an agent can say how the phone does as its server', () async {
    final phone = AppPhone(llm: obedientModel);
    await phone.open();
    final agent = phone.core.phone.agents.all.value.first;
    Future<Map<String, Object?>> ask() async {
      final result = await phone.core.host.tools.run(
        HostToolCall(
          name: 'host_status',
          arguments: const {},
          context: ToolContext(
            agentId: agent.id,
            principal: Principal.owner,
            workspace: agent.workspace,
            cancel: CancelToken(),
          ),
        ),
      );
      expect(result.isError, isFalse, reason: result.text);
      return jsonDecode(result.text) as Map<String, Object?>;
    }

    expect(await ask(), isNot(contains('last_looked_after_connections')));
    phone.native.system.emit(Woken(reason: NativeWakeReason.pulse));
    await pumpEventQueue();
    expect(await ask(), contains('last_looked_after_connections'));
  });

  test('a picture of a tool outlives the temporary files', () async {
    final phone = AppPhone(llm: obedientModel);
    await phone.open();
    final agent = phone.core.phone.agents.all.value.first;
    Future<ToolResult> use(Map<String, Object?> arguments) =>
        phone.core.host.tools.run(
          HostToolCall(
            name: 'screen',
            arguments: arguments,
            context: ToolContext(
              agentId: agent.id,
              sessionId: 's',
              turnId: 't',
              principal: Principal.owner,
              workspace: agent.workspace,
              cancel: CancelToken(),
            ),
          ),
        );
    phone.phone.apps.installed.add(
      const PhoneApp(id: 'com.example.app', name: 'Example'),
    );
    await use(const {
      'action': 'open_app',
      'app': 'Example',
      'task': 'Look at it',
    });
    final result = await use(const {'action': 'look', 'picture': true});
    final picture = result.media.single.blob;
    // The temporary folder of macOS is behind a link.
    final support = Directory(phone.paths.support).resolveSymbolicLinksSync();
    expect(picture.path, startsWith(support));
    phone.phone.dispose();
    final node = phone.core.phone.node.value!;
    final bytes = await NodeMedia(node).open(picture).expand((b) => b).toList();
    expect(bytes, hasLength(picture.bytes));
    expect(bytes, isNotEmpty);
  });

  test('a machine that is gone has no permission and no files left', () async {
    final phone = AppPhone(llm: obedientModel);
    // It was removed, and then the process ended before anybody else knew.
    final store = LendingStore.open(phone.paths.lending);
    await store.book.lend('studio');
    store.close();
    await phone.open(waitsForAgents: false);
    final book = phone.core.services.lending.book;
    await eventually(() => book.machines.isEmpty);
    expect(phone.native.sandbox.forgotten, ['machine:studio']);
  });

  test('machines do not wait for calendars that nobody borrows', () async {
    final phone = AppPhone(llm: obedientModel);
    final calendars = phone.phone.hold('calendars.list');
    await phone.open(waitsForAgents: false);
    await phone.core.beforeMachines;
    expect(calendars.isCompleted, isFalse);
    calendars.complete();
  });

  test('the app can end before it knows its calendars', () async {
    final phone = AppPhone(llm: obedientModel);
    final store = LendingStore.open(phone.paths.lending);
    await store.book.beginToForget('studio');
    store.close();
    final calendars = phone.phone.hold('calendars.list');
    await phone.open(waitsForAgents: false);
    final lending = phone.core.lending;
    await phone.endProcess();
    calendars.complete();
    await lending;
    await pumpEventQueue();
    // The next process does it.
    final left = LendingStore.open(phone.paths.lending);
    addTearDown(left.close);
    expect(left.book.machines, {'studio'});
  });

  for (final hasGoneThrough in [false, true]) {
    test(
      'saved sign-ins of version 1 come along '
      '${hasGoneThrough ? 'after an earlier version 2' : 'at once'}',
      () async {
        final phone = AppPhone(llm: obedientModel);
        if (hasGoneThrough) {
          await phone.open();
          await phone.endProcess();
        }
        phone.vault.values[OldSignIns.keyName] = oldProfileKey;
        final file = await writeOldProfile(
          Directory('${phone.paths.oldVersion}/${OldSignIns.folder}'),
          'work',
        );
        final before = file.readAsStringSync();
        await phone.open();
        final marker = File('${phone.paths.signIns.path}/version_1_done');
        await eventually(marker.existsSync);
        final saved = (await phone.signIns.all()).single;
        expect((saved.name, saved.sites.single), ('work', 'shop.test'));
        expect(file.readAsStringSync(), before);
        // The app must not put the key into its backup.
        final names = File(phone.paths.phone.secretNames);
        expect(
          names.existsSync() ? names.readAsStringSync() : '',
          isNot(contains(KeptSignIns.keyName)),
        );
      },
    );
  }

  test('deleting the old data waits for the saved sign-ins', () async {
    final phone = AppPhone(llm: obedientModel);
    final old = Directory(phone.paths.oldVersion);
    phone.vault.values[OldSignIns.keyName] = oldProfileKey;
    final profile = await writeOldProfile(
      Directory('${old.path}/${OldSignIns.folder}'),
      'work',
    );
    File('${old.path}/config.json').writeAsStringSync('{}');
    // Nothing can be written there, as when the storage is full.
    final folder = phone.paths.signIns;
    folder.parent.createSync(recursive: true);
    File(folder.path).writeAsStringSync('');
    await phone.open();
    final storage = phone.core.phone.storage;

    expect(await storage.deleteOldVersion(), isFalse);
    // The rest has made room. These and their key wait for the next try.
    expect(old.listSync().single.path, profile.parent.path);
    expect(profile.existsSync(), isTrue);
    expect(phone.vault.values, contains(OldSignIns.keyName));
    expect((await storage.facts()).isOldVersionWaiting, isFalse);

    File(folder.path).deleteSync();
    expect(await storage.deleteOldVersion(), isTrue);
    expect(old.existsSync(), isFalse);
    expect(phone.vault.values, isNot(contains(OldSignIns.keyName)));
    expect((await phone.signIns.all()).single.name, 'work');
  });

  test('deleting everything does not wait for them', () async {
    final phone = AppPhone(llm: obedientModel);
    await phone.open();
    await writeOldProfile(
      Directory('${phone.paths.oldVersion}/${OldSignIns.folder}'),
      'work',
    );
    phone.vault.values[OldSignIns.keyName] = oldProfileKey;
    phone.vault.isLocked = false;
    await phone.core.phone.storage.eraseEverything();
    expect(Directory(phone.paths.oldVersion).existsSync(), isFalse);
    expect(await phone.signIns.all(), isEmpty);
  });

  test('of the keychain only what version 1 wrote is deleted', () async {
    FlutterSecureStorage.setMockInitialValues({
      'api_key_openai': 'x',
      'secret_gateway_token': 'x',
      'flutterclaw_browser_profile_key_v1': 'x',
      'fc.vault': 'x',
    });
    await emptyOldKeychain();
    expect(await const FlutterSecureStorage().readAll(), {'fc.vault': 'x'});

    const key = OldSignIns.keyName;
    FlutterSecureStorage.setMockInitialValues({'api_key_x': 'x', key: 'x'});
    await emptyOldKeychain(keepsSignIns: true);
    expect(await const FlutterSecureStorage().readAll(), {key: 'x'});
  });
}
