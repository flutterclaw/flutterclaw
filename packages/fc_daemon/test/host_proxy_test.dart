import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_daemon/src/host/host_proxy.dart';
import 'package:fc_daemon/src/isolate/remote.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart' show FakePhoneModel;
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

/// Both ends live in one isolate here. The messages between them are copied all
/// the same, so what cannot travel is noticed.
const PhoneModelState _open = PhoneModelState(
  id: 'open',
  name: 'Open',
  readiness: PhoneModelReadiness.missing,
  contextWindow: 4096,
  provider: downloadedProviderId,
);

void main() {
  late FakeHost phone;
  late RemoteServer<HostServices> server;
  late Remote<HostServices> remote;
  late HostProxy proxy;

  Future<void> connect(FakeHost host) async {
    phone = host;
    server = RemoteServer<HostServices>(phone);
    remote = Remote<HostServices>(server.port);
    proxy = await HostProxy.connect(remote);
  }

  /// Lets messages that are on their way arrive: they keep their order, so an
  /// answer to a question that was asked later comes later.
  Future<void> settle() async {
    for (var i = 0; i < 3; i++) {
      await proxy.secrets.read('nothing');
    }
  }

  setUp(() => connect(FakeHost()));

  tearDown(() async {
    await proxy.close();
    remote.close();
    await server.close();
  });

  ToolContext context({
    CancelToken? cancel,
    void Function(ToolProgress progress)? onProgress,
  }) => ToolContext(
    agentId: 'main',
    principal: Principal.owner,
    workspace: '/work',
    cancel: cancel ?? CancelToken(),
    sessionId: 's1',
    callId: 'c1',
    turnId: 't1',
    onProgress: onProgress,
  );

  test('ends at the start what agents before it have left open', () {
    expect(phone.tools.beginnings, 1);
  });

  test('knows the phone from the start and follows it', () async {
    expect(proxy.status.batteryPercent, 80);
    expect(proxy.shell, isNull);
    final changes = <int?>[];
    proxy.statusChanges.listen((status) => changes.add(status.batteryPercent));
    phone.status = const DeviceStatus(platform: 'linux', batteryPercent: 12);
    await settle();
    expect(proxy.status.batteryPercent, 12);
    expect(changes, [12]);
  });

  test('lets the phone listen to a recording', () async {
    expect(await proxy.transcribe('/a', mimeType: 'audio/ogg'), isNull);
    phone.hears = 'Hello.';
    expect(await proxy.transcribe('/a', mimeType: 'audio/ogg'), 'Hello.');
  });

  test('lets the phone make a copy of a picture', () async {
    expect(await proxy.copyPicture('/a', maxSide: 9), isNull);
    phone.copiesPicture = (path, maxSide) => [...path.codeUnits, maxSide];
    expect(await proxy.copyPicture('/a', maxSide: 9), [47, 97, 9]);
  });

  test('has the phone say something into a file', () async {
    expect(proxy.speechSynthesis, isNull);
    await proxy.close();
    remote.close();
    await server.close();
    final speech = FakeSpeechSynthesis();
    await connect(FakeHost(speechSynthesis: speech));
    final sound = await proxy.speechSynthesis!.synthesize(
      'Good morning',
      language: 'en-GB',
    );
    expect(String.fromCharCodes(sound!), endsWith('Good morning'));
    expect(speech.said, [(text: 'Good morning', language: 'en-GB')]);
    speech.writesOpus = true;
    final note = await proxy.speechSynthesis!.synthesize(
      'Good morning',
      prefersOpus: true,
    );
    expect(isOgg(note!), isTrue);
    expect(isOgg(sound), isFalse);
    speech.isMute = true;
    expect(await proxy.speechSynthesis!.synthesize('Again'), isNull);
  });

  test('the model of the phone answers from there', () async {
    expect(proxy.phoneModel.state, isNull);
    final model = FakePhoneModel()
      ..answers = const [
        [
          PhoneModelText('Hi'),
          PhoneModelText(' there.'),
          PhoneModelEnd(
            calls: [
              PhoneModelCall(id: 'a', name: 'alarm', argumentsJson: '{"n":1}'),
            ],
            inputTokens: 9,
          ),
        ],
      ];
    phone
      ..phoneModel = model
      ..status = phone.status;
    await settle();
    expect(proxy.phoneModel.state, model.state);

    const request = PhoneModelRequest(
      model: ModelRef(phoneProviderId, 'gemini-nano'),
      system: 'Be kind.',
      turns: [PhoneModelTurn(LlmRole.user, 'Hello')],
      tools: [
        PhoneModelTool(name: 'alarm', description: '', parametersJson: '{}'),
      ],
    );
    final events = await proxy.phoneModel.answer(request).toList();
    expect(events.whereType<PhoneModelText>().map((e) => e.text), [
      'Hi',
      ' there.',
    ]);
    final end = events.last as PhoneModelEnd;
    expect(end.calls.single.argumentsJson, '{"n":1}');
    expect(end.inputTokens, 9);
    expect(model.requests.single.turns.single.text, 'Hello');
    expect(model.requests.single.tools.single.name, 'alarm');

    model.downloadable = const [_open];
    phone.status = phone.status;
    await settle();
    expect(proxy.phoneModel.downloadable, const [_open]);

    model.failure = const LlmException(
      LlmFailure.notConfigured,
      'Not on the screen',
      code: phoneModelBackgroundCode,
    );
    await expectLater(
      proxy.phoneModel.answer(request),
      emitsThrough(
        emitsError(
          isA<LlmException>().having(
            (error) => error.code,
            'code',
            phoneModelBackgroundCode,
          ),
        ),
      ),
    );

    model.isEndless = true;
    await proxy.phoneModel.answer(request).first;
    await settle();
    expect(model.stopped, 1);
  });

  test('follows the language of the phone', () async {
    expect(proxy.phrases('Allow once'), 'Allow once');
    final said = <String>[];
    proxy.statusChanges.listen((_) => said.add(proxy.phrases('Allow once')));
    phone
      ..phrases = const Phrases(
        language: 'de',
        translations: {'Allow once': 'Einmal erlauben'},
      )
      ..status = phone.status;
    await settle();
    expect(said, ['Einmal erlauben']);
    expect(proxy.phrases.language, 'de');
  });

  test('secrets go to the keychain of the phone', () async {
    await proxy.secrets.write('key', 'value');
    expect(await proxy.secrets.read('key'), 'value');
    expect(await phone.secrets.read('key'), 'value');
    await proxy.secrets.delete('key');
    expect(await proxy.secrets.read('key'), isNull);
  });

  group('tools of the phone', () {
    void install(List<HostTool> tools) => phone.tools
      ..tools.clear()
      ..tools.addAll(tools)
      ..notifyChanged();

    HostTool tool(String name, {bool isAvailable = true, String? action}) =>
        HostTool(
          descriptor: ToolDescriptor(
            name: name,
            description: 'Test tool.',
            parameters: const {'type': 'object'},
            toolset: 'device',
            risk: ToolRisk.read,
          ),
          isAvailable: isAvailable,
          actionRisks: {?action: ToolRisk.control},
        );

    test('are listed, and changes are announced once', () async {
      var changes = 0;
      proxy.tools.changes.listen((_) => changes++);
      install([tool('camera_snap')]);
      await settle();
      expect(proxy.tools.tools.single.descriptor.name, 'camera_snap');
      expect(changes, 1);

      // A change of the battery is none of the tools.
      phone.status = const DeviceStatus(batteryPercent: 50);
      await settle();
      expect(changes, 1);

      install([tool('camera_snap', isAvailable: false)]);
      await settle();
      expect(proxy.tools.tools.single.isAvailable, isFalse);
      expect(changes, 2);

      // The same name, but another action more or less.
      install([tool('camera_snap', isAvailable: false, action: 'film')]);
      await settle();
      expect(proxy.tools.tools.single.actionRisks, contains('film'));
      expect(changes, 3);
    });

    test('say whom an agent on the screen can reach, before it acts', () async {
      final reaches = <ScreenReach>[];
      proxy.tools.screenReaches.listen(reaches.add);
      phone.tools.handler = (_) async {
        phone.tools.screenReach = ScreenReach.chats;
        return const ToolResult(text: 'opened');
      };
      expect(proxy.tools.screenReach, ScreenReach.nobody);
      await proxy.tools.run(
        HostToolCall(name: 'screen', arguments: const {}, context: context()),
      );
      expect(proxy.tools.screenReach, ScreenReach.chats);
      await settle();
      expect(reaches, [ScreenReach.chats]);

      await proxy.tools.userAsked(isWaiting: true);
      expect(phone.tools.isUserAsked, isTrue);
    });

    test('run with their context and report progress', () async {
      phone.tools.handler = (call) async {
        call.context.onProgress?.call(const ToolProgress(message: 'Focusing'));
        return ToolResult(
          text:
              '${call.name} ${call.arguments['lens']} '
              '${call.context.sessionId} ${call.context.workspace}',
        );
      };
      final progress = <String?>[];
      final result = await proxy.tools.run(
        HostToolCall(
          name: 'camera_snap',
          arguments: const {'lens': 'back'},
          context: context(onProgress: (p) => progress.add(p.message)),
        ),
      );
      expect(result.text, 'camera_snap back s1 /work');
      expect(progress, ['Focusing']);
    });

    test('are told when the agent gives up', () async {
      final stopped = Completer<String?>();
      phone.tools.handler = (call) async {
        await call.context.cancel.whenCancelled;
        stopped.complete('stopped');
        return const ToolResult(text: 'late');
      };
      final cancel = CancelToken();
      final run = proxy.tools.run(
        HostToolCall(
          name: 'camera_snap',
          arguments: const {},
          context: context(cancel: cancel),
        ),
      );
      final outcome = expectLater(run, throwsA(isA<CancelledException>()));
      await settle();
      cancel.cancel('the owner said stop');
      await outcome;
      expect(await stopped.future, 'stopped');
    });

    test('say which actions differ and that they are for the owner', () async {
      install(const [
        HostTool(
          descriptor: ToolDescriptor(
            name: 'calendar',
            description: 'Test tool.',
            parameters: {'type': 'object'},
            toolset: 'device',
          ),
          actions: {'events': HostAction(needsScreen: false)},
          isOwnerOnly: true,
        ),
      ]);
      await settle();
      final tool = proxy.tools.tools.single;
      expect(tool.isOwnerOnly, isTrue);
      expect(tool.actions['events']!.needsScreen, isFalse);
      expect(tool.actions['events']!.isParallelSafe, isNull);
    });

    test('describe a call with all they know', () async {
      phone.tools.describer = (call) async => ToolActionSummary(
        action: 'Delete event ${call.arguments['id']}',
        explanation: 'For ${call.context.agentId} in ${call.context.turnId}.',
        scope: 's',
        scopeLabel: 'events',
        facts: const ActionFacts(
          operation: 'delete',
          content: 'Dentist',
          recipients: ['Ana', 'Ben'],
          path: 'a.txt',
          diff: '+a',
          site: 'example.com',
          runsOn: 'phone',
          canBeUndone: false,
        ),
      );
      final found = await proxy.tools.describe(
        HostToolCall(
          name: 'calendar',
          arguments: const {'id': 7},
          context: context(),
        ),
      );
      expect(found.action, 'Delete event 7');
      expect(found.explanation, 'For main in t1.');
      expect(found.scope, 's');
      expect(found.scopeLabel, 'events');
      final facts = found.facts;
      expect(facts.operation, 'delete');
      expect(facts.content, 'Dentist');
      expect(facts.recipients, ['Ana', 'Ben']);
      expect(facts.path, 'a.txt');
      expect(facts.diff, '+a');
      expect(facts.site, 'example.com');
      expect(facts.runsOn, 'phone');
      expect(facts.canBeUndone, isFalse);
      expect(phone.tools.calls, isEmpty);
    });

    test('stop describing when nobody waits any more', () async {
      final stopped = Completer<void>();
      phone.tools.describer = (call) async {
        await call.context.cancel.whenCancelled;
        stopped.complete();
        throw const CancelledException();
      };
      final cancel = CancelToken();
      final described = expectLater(
        proxy.tools.describe(
          HostToolCall(
            name: 'calendar',
            arguments: const {},
            context: context(cancel: cancel),
          ),
        ),
        throwsA(isA<CancelledException>()),
      );
      await settle();
      cancel.cancel('time limit');
      await described;
      await stopped.future;
    });

    test('hear of the end of a turn', () async {
      await proxy.tools.turnEnded('t1');
      expect(phone.tools.endedTurns, ['t1']);
    });

    test('fail with the error of the phone', () async {
      phone.tools.handler = (_) => throw const FormatException('No such lens');
      await expectLater(
        proxy.tools.run(
          HostToolCall(
            name: 'camera_snap',
            arguments: const {},
            context: context(),
          ),
        ),
        throwsFormatException,
      );
    });
  });

  group('the shell', () {
    late FakeShell shell;

    setUp(() async {
      await proxy.close();
      remote.close();
      await server.close();
      shell = FakeShell();
      await connect(FakeHost(shell: shell));
    });

    test('says whether it is ready', () async {
      expect(proxy.shell!.isReady, isTrue);
      shell.isReady = false;
      phone.status = const DeviceStatus(batteryPercent: 1);
      await settle();
      expect(proxy.shell!.isReady, isFalse);
    });

    test('sets up its system', () async {
      const setup = ShellSetup(downloadBytes: 5, installedBytes: 9);
      final there = shell
        ..isReady = false
        ..setup = setup;
      phone.status = const DeviceStatus(batteryPercent: 1);
      await settle();
      final here = proxy.shell! as SetUpShell;
      expect(here.setup, setup);
      there.onSetUp = (_, _) =>
          throw const ShellSetupFailure(ShellSetupProblem.offline);
      await expectLater(
        here.setUp(cancel: CancelToken()),
        throwsA(
          isA<ShellSetupFailure>().having(
            (failure) => failure.problem,
            'problem',
            ShellSetupProblem.offline,
          ),
        ),
      );
      there.onSetUp = (_, onProgress) async => onProgress!(0.5);
      final seen = <double>[];
      await here.setUp(cancel: CancelToken(), onProgress: seen.add);
      expect(seen, [0.5]);
      expect(here.isReady, isTrue);
      expect(here.setup, isNull);
    });

    test('streams the output and keeps its end', () async {
      shell.handler = (_, _) async =>
          ShellResult(output: List.filled(100, 65)..[99] = 66, exitCode: 3);
      final chunks = <int>[];
      final result = await proxy.shell!.run(
        const ShellCommand(
          owner: ShellOwner.agent('main'),
          command: 'yes',
          maxOutputBytes: 10,
        ),
        cancel: CancelToken(),
        onOutput: chunks.addAll,
      );
      expect(shell.commands.single.owner, const ShellOwner.agent('main'));
      expect(result.exitCode, 3);
      expect(result.output, [...List.filled(9, 65), 66]);
      expect(result.wasTruncated, isTrue);
      expect(chunks, hasLength(100));
    });

    test('what is typed reaches the command', () async {
      shell.handler = (command, _) async => ShellResult(
        output: [for (final chunk in await command.typed!.toList()) ...chunk],
        exitCode: 0,
      );
      final typed = StreamController<List<int>>()
        ..add([121, 10])
        ..add([110, 10]);
      unawaited(typed.close());
      final result = await proxy.shell!.run(
        ShellCommand(
          owner: const ShellOwner.agent('main'),
          command: 'ask',
          typed: typed.stream,
        ),
        cancel: CancelToken(),
      );
      expect(result.output, [121, 10, 110, 10]);
    });

    test('a stopped command ends at once with what it said', () async {
      final started = Completer<void>();
      final ended = Completer<void>();
      shell.handler = (_, cancel) async {
        started.complete();
        await cancel.whenCancelled;
        // It takes a while to end.
        await ended.future;
        return const ShellResult(output: [], exitCode: 137);
      };
      final cancel = CancelToken();
      final run = proxy.shell!.run(
        const ShellCommand(owner: ShellOwner.agent('main'), command: 'sleep'),
        cancel: cancel,
      );
      await started.future;
      cancel.cancel();
      final result = await run;
      expect(result.exitCode, 130);
      ended.complete();
    });
  });

  group('permission to work in the background', () {
    test('is held until it is given back', () async {
      final lease = await proxy.leases.acquire(WorkKind.turn);
      expect(phone.leases.held.single.kind, WorkKind.turn);
      await lease.release();
      await settle();
      expect(phone.leases.held, isEmpty);
    });

    test('the system can take it away', () async {
      final lease = await proxy.leases.acquire(WorkKind.transfer);
      phone.leases.all.single.expire();
      await lease.expired.timeout(const Duration(seconds: 1));
      // The runtime still saves its work, and gives it back afterwards.
      expect(phone.leases.held, hasLength(1));
      await lease.release();
      await settle();
      expect(phone.leases.held, isEmpty);
    });
  });

  test('alarms are set, and waking up is passed on', () async {
    var wakes = 0;
    proxy.wakes.wakes.listen((_) => wakes++);
    final at = DateTime.utc(2027, 1, 2, 3);
    await proxy.wakes.schedule(at);
    expect(phone.wakes.at, at);
    phone.wakes.wake();
    await settle();
    expect(wakes, 1);
  });

  test('places are watched, and a crossing is told and confirmed', () async {
    const home = WatchedPlace(id: 'a', latitude: 1, longitude: 2, radius: 200);
    final crossings = <PlaceCrossing>[];
    proxy.places.crossings.listen(crossings.add);
    await proxy.places.watch(const [home]);
    expect(phone.places.watched, const [home]);
    phone.places.cross(
      PlaceCrossing(
        id: 'c1',
        placeId: 'a',
        isInside: true,
        at: DateTime.utc(2027),
      ),
    );
    await settle();
    expect(crossings.single.placeId, 'a');
    await proxy.places.confirm('c1');
    expect(phone.places.confirmed, ['c1']);
  });

  test('notifications appear and disappear in order', () async {
    proxy.notifier
      ..show(
        const HostNotice(
          kind: NoticeKind.approval,
          id: 'a',
          agentId: 'main',
          title: 'May I?',
          body: 'Delete a file',
        ),
      )
      ..dismiss('a');
    await settle();
    expect(phone.notifier.history.single.title, 'May I?');
    expect(phone.notifier.visible, isEmpty);
  });

  test('calls fail when the phone side is gone', () async {
    remote.close();
    await expectLater(proxy.secrets.read('key'), throwsA(isA<RemoteGone>()));
  });
}
