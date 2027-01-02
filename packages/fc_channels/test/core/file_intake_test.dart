import 'dart:async';
import 'dart:io';

import 'package:fc_channels/fc_channels.dart';
import 'package:fc_channels/src/core/file_intake.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'support/virtual_time.dart';

void main() {
  late TestRuntime phone;
  late VirtualTime time;
  late int opened;

  setUp(() async {
    phone = await TestRuntime.open(tearDown: addTearDown);
    time = VirtualTime();
    opened = 0;
  });

  /// A file whose first downloads go as [failures] say, and the next ones well.
  IncomingFile file(List<Exception> failures, {bool breaksLater = false}) =>
      IncomingFile(
        name: 'voice.ogg',
        mimeType: 'audio/ogg',
        open: (_) async* {
          final attempt = opened++;
          if (attempt >= failures.length) {
            yield [1, 2, 3, 4];
            return;
          }
          if (breaksLater) yield [1, 2];
          throw failures[attempt];
        },
      );

  Future<({List<Attachment> attachments, List<String> missing})> fetch(
    List<IncomingFile> files, [
    CancelToken? cancel,
  ]) => time.zone(
    () => FileIntake(
      phone.runtime,
      time,
    ).fetch(files, cancel: cancel ?? CancelToken(), worthData: (_) => false),
  );

  const dropped = ServiceUnreachable('dropped', mayHaveArrived: true);

  test('a dropped connection is tried again from the start', () async {
    final fetched = fetch([
      file([dropped, const SocketException('away')], breaksLater: true),
    ]);
    await phone.until(() => time.timers == 1);
    await time.pass(const Duration(seconds: 2));
    await phone.until(() => opened == 2 && time.timers == 1);
    await time.pass(const Duration(seconds: 4));
    expect(opened, 2);
    await time.pass(const Duration(seconds: 1));
    final (:attachments, :missing) = await fetched;
    expect(missing, isEmpty);
    expect(attachments.single.blob.bytes, 4);
  });

  test('a third failure is told to the agent', () async {
    final fetched = fetch([
      file([dropped, TimeoutException('slow'), dropped]),
    ]);
    for (final wait in [2, 5]) {
      await phone.until(() => time.timers == 1);
      await time.pass(Duration(seconds: wait));
    }
    final (:attachments, :missing) = await fetched;
    expect(attachments, isEmpty);
    expect(missing.single, contains('the download failed'));
    expect(opened, 3);
  });

  test('a refusal is not asked for again', () async {
    final (attachments: _, :missing) = await fetch([
      file([
        const ServiceUnreachable('no', mayHaveArrived: true, isLasting: true),
      ]),
    ]);
    expect(missing.single, contains('the download failed'));
    expect(opened, 1);
    expect(time.timers, 0);
  });

  test('a wait ends at once when the work is cancelled', () async {
    final cancel = CancelToken();
    final fetched = expectLater(
      fetch([
        file([dropped]),
      ], cancel),
      throwsA(isA<CancelledException>()),
    );
    await phone.until(() => time.timers == 1);
    cancel.cancel();
    await fetched;
    expect(opened, 1);
    expect(time.timers, 0);
  });

  test('a chat does not wait for many lost files for long', () async {
    final all = [for (var i = 0; i < 120; i++) dropped];
    final files = [for (var i = 0; i < 40; i++) file(all)];
    final fetched = fetch(files);
    var isDone = false;
    fetched.whenComplete(() => isDone = true).ignore();
    while (!isDone) {
      await phone.until(() => isDone || time.timers == 1);
      await time.pass(const Duration(seconds: 1));
    }
    expect((await fetched).missing, hasLength(40));
    expect(time.elapsed(), lessThan(const Duration(seconds: 65)));
  });

  test('the limit of the service is named, and by its own name', () async {
    const limit = FileTooLarge(20 << 20, 'more than Telegram gives');
    Future<String> reason(int bytes) async => (await fetch([
      IncomingFile(
        name: 'contract.pdf',
        mimeType: 'application/pdf',
        bytes: bytes,
        limit: limit,
        open: (_) => throw StateError('not wanted'),
      ),
    ])).missing.single;
    expect(await reason(22 << 20), contains('more than Telegram gives'));
    phone.host.status = const DeviceStatus(isMetered: true);
    // On another network it would fail as well.
    expect(await reason(22 << 20), contains('more than Telegram gives'));
    expect(await reason(9 << 20), contains('5 MB on mobile data'));
  });
}
