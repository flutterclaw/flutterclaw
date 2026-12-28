import 'dart:async';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/store/state_db.dart';
import 'package:fc_runtime/testing.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

/// The battery gives out. Unlike the end of the process, this takes with it what
/// the system has not written to the flash memory yet.
void main() {
  late _Flash flash;
  late ManualClock clock;
  late TestRuntime phone;

  setUp(() async {
    flash = _Flash();
    // Not as the default: tests of other files run in this process.
    sqlite3.registerVirtualFileSystem(flash);
    StateDb.fileSystem = flash.name;
    // Before the runtime, so that it goes after it.
    addTearDown(() {
      StateDb.fileSystem = null;
      sqlite3.unregisterVirtualFileSystem(flash);
    });
    clock = ManualClock(DateTime.utc(2026, 3, 4, 8));
    phone = await TestRuntime.open(tearDown: addTearDown, clock: clock);
  });

  Future<void> losePower() async {
    final left = flash.written;
    await phone.runtime.close(grace: Duration.zero);
    flash.replace(left);
    await phone.restart();
    await pumpEventQueue();
  }

  test('a message that was accepted is still there', () async {
    phone.model.hangs();
    await phone.submit('Order the pizza');
    await phone.until(() => phone.model.requests.length == 1);
    phone.model.says('It is on its way.');
    await losePower();
    await phone.next<TurnCompleted>();
    expect(phone.transcript(), [
      'user: Order the pizza',
      'assistant: It is on its way.',
    ]);
  });

  test('what a tool may have done is not done again', () async {
    final mail = FakeTool(
      'send_mail',
      risk: ToolRisk.write,
      handler: (_, context) => context.cancel.race(Completer<Never>().future),
    );
    phone.runtime.tools.register(mail);
    phone.model.calls('send_mail');
    await phone.submit('Write to Ben');
    await phone.until(() => mail.calls.isNotEmpty);
    await losePower();
    final open = phone.runtime.sessions.snapshot(phone.sessionId).pending;
    expect(open.single.status, AdmissionStatus.unknown);
  });

  test('a routine does not run twice', () async {
    final job = await phone.runtime.cron.create(
      const CronDraft(
        agentId: 'default',
        name: 'Report',
        prompt: 'Send the report',
        schedule: RunOnCron('0 9 * * *', timeZone: 'UTC'),
      ),
      by: Principal.owner,
    );
    phone.model.says('Sent.');
    clock.advance(const Duration(hours: 1));
    phone.host.wakes.wake();
    await phone.until(() => phone.model.requests.isNotEmpty);
    await losePower();
    expect(
      phone.runtime.cron.find(job.id)!.nextRunAt,
      DateTime.utc(2026, 3, 5, 9),
    );
  });
}

/// Files that know what of them is on the flash memory.
final class _Flash extends BaseVirtualFileSystem {
  _Flash() : super(name: 'flash');

  final InMemoryFileSystem _files = InMemoryFileSystem(name: 'inner');
  final Map<String, Uint8List> _written = {};

  Map<String, Uint8List> get written => {..._written};

  void replace(Map<String, Uint8List> files) {
    _files.fileData.clear();
    for (final MapEntry(key: path, value: bytes) in files.entries) {
      final file = _files
          .xOpen(Sqlite3Filename(path), SqlFlag.SQLITE_OPEN_CREATE)
          .file;
      file
        ..xWrite(bytes, 0)
        ..xClose();
    }
  }

  @override
  XOpenResult xOpen(Sqlite3Filename path, int flags) {
    final opened = _files.xOpen(path, flags);
    return (
      outFlags: opened.outFlags,
      file: _FlashFile(opened.file, () {
        final name = path.path;
        final bytes = _files.fileData[name];
        if (name == null || bytes == null) return;
        _written[name] = Uint8List.fromList(bytes);
      }),
    );
  }

  @override
  void xDelete(String path, int syncDir) {
    _files.xDelete(path, syncDir);
    _written.remove(path);
  }

  @override
  int xAccess(String path, int flags) => _files.xAccess(path, flags);

  @override
  String xFullPathName(String path) => _files.xFullPathName(path);

  @override
  void xSleep(Duration duration) {}
}

final class _FlashFile extends BaseVfsFile {
  _FlashFile(this._file, this._sync);

  final VirtualFileSystemFile _file;
  final void Function() _sync;

  @override
  int readInto(Uint8List buffer, int offset) =>
      (_file as BaseVfsFile).readInto(buffer, offset);

  @override
  void xSync(int flags) => _sync();

  @override
  void xWrite(Uint8List buffer, int fileOffset) =>
      _file.xWrite(buffer, fileOffset);

  @override
  void xTruncate(int size) => _file.xTruncate(size);

  @override
  int xFileSize() => _file.xFileSize();

  @override
  void xLock(int mode) => _file.xLock(mode);

  @override
  void xUnlock(int mode) => _file.xUnlock(mode);

  @override
  int xCheckReservedLock() => _file.xCheckReservedLock();

  @override
  void xClose() => _file.xClose();
}
