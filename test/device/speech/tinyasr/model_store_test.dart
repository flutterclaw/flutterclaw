import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/speech/tinyasr/model_store.dart';
import 'package:flutterclaw/device/speech/tinyasr/packs.dart';
import 'package:path/path.dart' as p;

import 'bench.dart';

void main() {
  late Directory home;
  late ModelServer server;
  late ModelStore store;
  late TinyAsrPack spanish;
  late TinyAsrPack german;

  setUp(() async {
    home = await Directory.systemTemp.createTemp('models');
    server = await ModelServer.start();
    store = ModelStore(
      Directory(p.join(home.path, 'tinyasr')),
      voice: server.offer('voice.onnx', 'voice'),
      connect: server.connect,
    );
    spanish = TinyAsrPack(server.offer('es.tzf', 'hola'), 'es');
    german = TinyAsrPack(server.offer('de.tzf', 'hallo'), 'de');
  });
  tearDown(() async {
    await server.close();
    await home.delete(recursive: true);
  });

  Future<List<double>> fetch(TinyAsrPack pack, {CancelToken? cancel}) async {
    final steps = <double>[];
    await store.fetch(
      pack,
      cancel: cancel ?? CancelToken(),
      onProgress: steps.add,
    );
    return steps;
  }

  test('what comes is checked, unpacked and counted', () async {
    expect(store.has(spanish), isFalse);
    final steps = await fetch(spanish);
    expect(store.has(spanish), isTrue);
    expect(store.fileOf(spanish.model).readAsStringSync(), 'hola');
    expect(steps.last, 1);
    expect(steps, orderedEquals([...steps]..sort()));
  });

  test('another language takes the place of the first', () async {
    await fetch(spanish);
    await fetch(german);
    expect(filesOf(store), {'voice.onnx', 'de.tzf'});
    expect(server.asked, ['voice.onnx.gz', 'es.tzf.gz', 'de.tzf.gz']);
  });

  test('damaged files are not kept, and the old model stays', () async {
    await fetch(german);
    server.damage(spanish.model);
    await expectLater(fetch(spanish), throwsA(isA<DamagedDownload>()));
    expect(filesOf(store), {'voice.onnx', 'de.tzf'});
    server.lengthen(spanish.model);
    await expectLater(fetch(spanish), throwsA(isA<DamagedDownload>()));
    server.lose(spanish.model);
    await expectLater(fetch(spanish), throwsA(isA<HttpException>()));
    expect(filesOf(store), {'voice.onnx', 'de.tzf'});
  });

  test('a download that is given up leaves nothing', () async {
    final held = Completer<void>();
    server.holding = held.future;
    final cancel = CancelToken();
    final fetching = fetch(spanish, cancel: cancel);
    final failed = expectLater(fetching, throwsA(isA<CancelledException>()));
    while (server.asked.isEmpty) {
      await pumpEventQueue();
    }
    cancel.cancel();
    await failed;
    held.complete();
    expect(filesOf(store), isEmpty);
  });

  test('clear deletes everything, also when nothing is there', () async {
    await store.clear();
    await fetch(spanish);
    await store.clear();
    expect(filesOf(store), isEmpty);
    expect(store.has(spanish), isFalse);
  });
}
