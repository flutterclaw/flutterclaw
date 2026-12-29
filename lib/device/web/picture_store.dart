import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart' show SafeHttp, SafeHttpException;
import 'package:path/path.dart' as p;

import '../../app/services/web_pictures.dart';

/// Fetches pictures the way agents fetch pages: without cookies, and never from
/// the home network. What was fetched stays in a folder that the system may
/// empty.
final class PictureStore implements WebPictures {
  PictureStore(
    this._folder, {
    SafeHttp? http,
    this.maxBytes = 12 * 1024 * 1024,
    this.maxFolderBytes = 120 * 1024 * 1024,
  }) : _http = http ?? SafeHttp();

  final Directory _folder;
  final SafeHttp _http;

  /// The largest picture.
  final int maxBytes;

  /// Of all that are kept. The ones that were not looked at for longest go
  /// first.
  final int maxFolderBytes;

  final Map<Uri, Future<Uint8List>> _loading = {};

  @override
  Future<Uint8List> read(Uri address) =>
      _loading[address] ??= _read(address).whenComplete(() {
        _loading.remove(address);
      });

  /// The name says nothing about the address.
  File _fileOf(Uri address) =>
      File(p.join(_folder.path, '${sha256.convert(utf8.encode('$address'))}'));

  Future<Uint8List> _read(Uri address) async {
    final file = _fileOf(address);
    try {
      final bytes = await file.readAsBytes();
      await file.setLastModified(DateTime.now());
      return bytes;
    } on FileSystemException {
      // It is not there yet.
    }
    final bytes = await _fetch(address);
    try {
      await _keep(file, bytes);
    } on FileSystemException {
      // A full phone still shows it.
    }
    return bytes;
  }

  Future<Uint8List> _fetch(Uri address) async {
    final response = await _http.send(
      'GET',
      address,
      cancel: CancelToken.never,
      headers: {HttpHeaders.acceptHeader: 'image/*'},
    );
    final type = response.mimeType;
    final isPicture =
        type.startsWith('image/') ||
        type.isEmpty ||
        type == 'application/octet-stream';
    if (!response.isOk || !isPicture) {
      response.discard();
      throw const SafeHttpException('There is no picture at this address.');
    }
    final (:bytes, :wasCut) = await response.read(maxBytes: maxBytes);
    if (wasCut) throw const SafeHttpException('The picture is too large.');
    if (bytes.isEmpty) throw const SafeHttpException('The picture is empty.');
    return bytes;
  }

  Future<void> _keep(File file, Uint8List bytes) async {
    await _folder.create(recursive: true);
    // Half a picture must not be taken for a whole one later.
    final part = File('${file.path}.part');
    await part.writeAsBytes(bytes);
    await part.rename(file.path);
    await _makeRoom();
  }

  Future<void> _makeRoom() async {
    final all = <(File, FileStat)>[
      await for (final one in _folder.list())
        if (one is File) (one, one.statSync()),
    ]..sort((a, b) => b.$2.modified.compareTo(a.$2.modified));
    var size = 0;
    for (final (file, stat) in all) {
      size += stat.size;
      if (size > maxFolderBytes) await file.delete();
    }
  }

  @override
  Future<void> clear() async {
    if (_folder.existsSync()) await _folder.delete(recursive: true);
  }
}
