import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_native/fc_native.dart';
import 'package:fc_native/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/open_models.dart';
import 'package:flutterclaw/host/built_in/models_on_phone.dart';
import 'package:flutterclaw/host/built_in/phone_built_in.dart';
import 'package:flutterclaw/host/open_models/open_model_file.dart';
import 'package:flutterclaw/host/open_models/open_model_store.dart';
import 'package:flutterclaw/host/open_models/phone_open_models.dart';

void main() {
  final content = Uint8List.fromList(
    List.generate(5 << 20, (index) => index * 7 % 251),
  );
  const id = 'small';
  const ref = ModelRef(downloadedProviderId, id);

  late Directory directory;
  late HttpServer server;
  late FakeBuiltIn phone;
  late OpenModelFile file;
  late OpenModelStore store;
  late PhoneOpenModels models;
  late int? free;
  late int changes;

  /// What was asked for of the file, and how each question is answered.
  late List<String?> ranges;
  late Future<void> Function(HttpRequest request, int from) serve;

  Future<void> all(HttpRequest request, int from) async {
    request.response
      ..statusCode = from > 0 ? HttpStatus.partialContent : HttpStatus.ok
      ..add(Uint8List.sublistView(content, from));
    await request.response.close();
  }

  /// Breaks off after [count] bytes.
  Future<void> Function(HttpRequest, int) only(int count) =>
      (request, from) async {
        request.response
          ..statusCode = from > 0 ? HttpStatus.partialContent : HttpStatus.ok
          ..contentLength = content.length - from
          ..add(Uint8List.sublistView(content, from, from + count));
        // Too little for its length, so this ends the connection.
        await request.response.close();
      };

  PhoneOpenModels open(OpenModelFile file) => PhoneOpenModels(
    phone,
    store: store,
    freeSpace: () async => free,
    isAndroid: false,
    files: [file],
  )..onChanged = () => changes++;

  OpenModelFile fileOf({String? digest, int memory = 8}) => OpenModelFile(
    id: id,
    name: 'Small',
    maker: 'Somebody',
    origin: 'http://127.0.0.1:${server.port}',
    repository: 'some/model',
    revision: 'abc',
    file: 'small.litertlm',
    bytes: content.length,
    sha256: digest ?? sha256.convert(content).toString(),
    windows: {memory: 4096, memory * 2: 9000},
    topK: 20,
    topP: 0.8,
    temperature: 0.7,
    looksAheadOnAndroid: true,
  );

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('open_models');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    ranges = [];
    serve = all;
    server.listen((request) {
      final range = request.headers.value(HttpHeaders.rangeHeader);
      ranges.add(range);
      final from = range == null
          ? 0
          : int.parse(RegExp(r'\d+').firstMatch(range)!.group(0)!);
      unawaited(serve(request, from).onError((_, _) {}));
    });
    phone = FakeBuiltIn()
      ..ability = OpenModelAbility(isPossible: true, memoryBytes: 8);
    free = null;
    changes = 0;
    file = fileOf();
    store = OpenModelStore(directory);
    models = open(file);
    await models.look();
    addTearDown(() async {
      models.close();
      await server.close(force: true);
      directory.deleteSync(recursive: true);
    });
  });

  OpenModelState state() => models.all.value.single.state;

  test('what the catalog says fits together', () {
    expect(openModelFiles.map((file) => file.id).toSet(), hasLength(4));
    for (final file in openModelFiles) {
      expect(file.sha256, hasLength(64));
      expect(file.uri.host, 'huggingface.co');
      expect(file.uri.path, endsWith('/${file.revision}/${file.file}'));
    }
  });

  test('only those that fit into the memory are offered', () async {
    final others = open(fileOf(memory: 9));
    addTearDown(others.close);
    await others.look();
    expect(others.all.value, isEmpty);
    expect(others.states, isEmpty);
  });

  test('a phone with more memory lets it read more', () async {
    phone.ability = OpenModelAbility(isPossible: true, memoryBytes: 17);
    await models.look();
    expect(models.states.single.contextWindow, 9000);
    final [large, _, larger, long] = openModelFiles;
    expect(large.windowFor(8000000000), 0);
    expect(larger.windowFor(7700000000), 0);
    expect(larger.windowFor(11900000000), 16384);
    expect(long.windowFor(7700000000), 8192);
    expect(long.windowFor(11900000000), 32768);
  });

  test('is downloaded, checked and there for the agents', () async {
    expect(state(), isA<OpenModelMissing>());
    expect(models.states.single.readiness, PhoneModelReadiness.missing);
    final seen = <Type>{};
    models.all.changes.listen((_) => seen.add(state().runtimeType));
    changes = 0;
    await models.fetch(id);
    await pumpEventQueue();
    expect(state(), isA<OpenModelReady>());
    expect(seen, containsAll([OpenModelLoading, OpenModelChecking]));
    expect(models.states.single.ref, ref);
    expect(models.states.single.readiness, PhoneModelReadiness.ready);
    expect(store.fileOf(file).readAsBytesSync(), content);
    // Progress is nothing to the agents.
    expect(changes, 2);
  });

  test('goes on where the connection broke', () async {
    final answers = [only(3 << 20), all];
    serve = (request, from) => answers.removeAt(0)(request, from);
    await models.fetch(id);
    expect(state(), isA<OpenModelReady>());
    expect(ranges, hasLength(2));
    expect(ranges.last, matches(r'^bytes=\d+-$'));
  });

  test('starts again when the server does not send parts', () async {
    final answers = [
      only(3 << 20),
      (HttpRequest request, int _) => all(request, 0),
    ];
    serve = (request, from) => answers.removeAt(0)(request, from);
    await models.fetch(id);
    expect(state(), isA<OpenModelReady>());
  });

  test('gives up without a connection, and goes on when the user is '
      'back', () async {
    serve = only(1000);
    await models.fetch(id);
    expect(
      state(),
      isA<OpenModelMissing>().having(
        (state) => state.trouble,
        'trouble',
        DownloadTrouble.connection,
      ),
    );
    serve = all;
    models.comeBack();
    await models.fetch(id);
    expect(state(), isA<OpenModelReady>());
  });

  test('one that is not what its maker published is thrown away, and not '
      'downloaded again by itself', () async {
    final damaged = open(fileOf(digest: '0' * 64));
    addTearDown(damaged.close);
    await damaged.look();
    await damaged.fetch(id);
    expect(store.doneOf(file), 0);
    expect(store.has(file), isFalse);
    final asked = ranges.length;
    damaged.comeBack();
    await pumpEventQueue();
    expect(ranges, hasLength(asked));
    expect(damaged.all.value.single.state, isA<OpenModelMissing>());
  });

  test('is not begun without room for it', () async {
    free = content.length;
    await models.fetch(id);
    expect((state() as OpenModelMissing).trouble, DownloadTrouble.noSpace);
    expect(ranges, isEmpty);
  });

  test('stops when the user wants it, and keeps what is here', () async {
    final arrived = Completer<void>();
    serve = (request, from) async {
      request.response.add(Uint8List.sublistView(content, 0, 2 << 20));
      await request.response.flush();
    };
    models.all.changes.listen((_) {
      if (state() case OpenModelLoading(done: > 0.1)
          when !arrived.isCompleted) {
        arrived.complete();
      }
    });
    final fetching = models.fetch(id);
    await arrived.future;
    models.pause(id);
    await fetching;
    final now = state() as OpenModelMissing;
    expect(now.trouble, isNull);
    expect(now.done, greaterThan(0.1));
    await models.delete(id);
    expect((state() as OpenModelMissing).done, 0);
  });

  test('goes with everything else that is deleted', () async {
    await models.fetch(id);
    await models.deleteAll();
    expect(directory.listSync(), isEmpty);
    expect(state(), isA<OpenModelMissing>());
  });

  group('an answer', () {
    ModelsOnPhone all() {
      final builtIn = PhoneBuiltIn(phone, isAndroid: false);
      addTearDown(builtIn.close);
      return ModelsOnPhone(builtIn, models);
    }

    const question = PhoneModelRequest(
      model: ref,
      system: '',
      turns: [PhoneModelTurn(LlmRole.user, 'Tea?')],
      tools: [],
    );

    test('comes from the file, and tells how fast it was', () async {
      await models.fetch(id);
      await all().answer(question).drain<void>();
      final sent = phone.requests.single.openModel!;
      expect(sent.path, store.fileOf(file).path);
      expect(sent.contextWindow, 4096);
      expect(sent.looksAhead, isFalse);
      expect(Directory(sent.cacheDirectory).existsSync(), isTrue);

      phone.answers.add(
        (id) => [
          BuiltInAnswered(
            id: id,
            calls: const [],
            isCut: true,
            speed: OpenModelSpeed(
              loadMs: 1200,
              firstMs: 400,
              readPerSecond: 1100,
              writtenPerSecond: 40,
            ),
          ),
        ],
      );
      final pace = await models.measure(id);
      expect(pace.tokensPerSecond, 40);
      expect(pace.loading, const Duration(milliseconds: 1200));
    });

    test('is refused while the model is not here', () async {
      await expectLater(
        all().answer(question),
        emitsError(
          isA<LlmException>()
              .having((error) => error.code, 'code', phoneModelMissingCode)
              .having((error) => error.provider, 'provider', 'downloaded'),
        ),
      );
      expect(phone.requests, isEmpty);
    });

    test('is over for a model that was deleted, with all of it', () async {
      await models.fetch(id);
      await all().answer(question).drain<void>();
      await models.delete(id);
      expect(phone.closed, 1);
      expect(directory.listSync(), isEmpty);
      expect(models.states.single.readiness, PhoneModelReadiness.missing);
    });
  });
}
