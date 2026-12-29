import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// A disk for `IOOverrides.runWithIOOverrides`, with which the process dies at the
/// operation with the number [limit]: that one and all after it do nothing. A file
/// that is written then has only half of the bytes.
///
/// It knows what is done to files at once and not in the background.
final class DyingDisk extends IOOverrides {
  DyingDisk(this.root, this.limit);

  /// Only what is below it can fail.
  final String root;
  final int limit;
  int operations = 0;

  bool get isDead => operations >= limit;

  void check(String path) {
    if (isDead && p.isWithin(root, path)) {
      throw FileSystemException('Gone', path, const OSError('Gone', 5));
    }
  }

  void step(String path) {
    check(path);
    if (p.isWithin(root, path)) operations++;
  }

  @override
  File createFile(String path) => _DyingFile(super.createFile(path), this);

  @override
  Directory createDirectory(String path) =>
      _DyingDirectory(super.createDirectory(path), this);
}

final class _DyingFile implements File {
  _DyingFile(this._file, this._disk);

  final File _file;
  final DyingDisk _disk;

  @override
  String get path => _file.path;

  @override
  Directory get parent => _DyingDirectory(_file.parent, _disk);

  @override
  bool existsSync() => _file.existsSync();

  @override
  int lengthSync() => _file.lengthSync();

  @override
  DateTime lastModifiedSync() => _file.lastModifiedSync();

  @override
  void setLastModifiedSync(DateTime time) {
    _disk.step(path);
    _file.setLastModifiedSync(time);
  }

  @override
  Uint8List readAsBytesSync() {
    _disk.check(path);
    return _file.readAsBytesSync();
  }

  @override
  void writeAsBytesSync(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) {
    if (_disk.isDead) {
      if (p.isWithin(_disk.root, path) && _disk.operations == _disk.limit) {
        _disk.operations++;
        _file.writeAsBytesSync(bytes.sublist(0, bytes.length ~/ 2));
      }
      throw FileSystemException('Gone', path, const OSError('Gone', 5));
    }
    _disk.step(path);
    _file.writeAsBytesSync(bytes, mode: mode, flush: flush);
  }

  @override
  RandomAccessFile openSync({FileMode mode = FileMode.read}) {
    _disk.step(path);
    return _file.openSync(mode: mode);
  }

  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) async =>
      openSync(mode: mode);

  @override
  File renameSync(String newPath) {
    _disk.step(path);
    return _file.renameSync(newPath);
  }

  @override
  void deleteSync({bool recursive = false}) {
    _disk.step(path);
    _file.deleteSync(recursive: recursive);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('${invocation.memberName} is not watched');
}

final class _DyingDirectory implements Directory {
  _DyingDirectory(this._directory, this._disk);

  final Directory _directory;
  final DyingDisk _disk;

  @override
  String get path => _directory.path;

  @override
  bool existsSync() => _directory.existsSync();

  @override
  String resolveSymbolicLinksSync() => _directory.resolveSymbolicLinksSync();

  @override
  void createSync({bool recursive = false}) {
    _disk.step(path);
    _directory.createSync(recursive: recursive);
  }

  @override
  void deleteSync({bool recursive = false}) {
    _disk.step(path);
    _directory.deleteSync(recursive: recursive);
  }

  @override
  Directory renameSync(String newPath) {
    _disk.step(path);
    return _directory.renameSync(newPath);
  }

  @override
  List<FileSystemEntity> listSync({
    bool recursive = false,
    bool followLinks = true,
  }) => _directory.listSync(recursive: recursive, followLinks: followLinks);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('${invocation.memberName} is not watched');
}
