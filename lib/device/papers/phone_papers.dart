import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_native/fc_native.dart'
    show NativeErrorCode, NativeException, NativePapers;
import 'package:fc_phone/fc_phone.dart';

import '../camera/temp_files.dart';
import '../outside/handed_files.dart';
import '../permissions/guard.dart';
import '../screen/jpeg_size.dart';

/// Reads PDF files with PDFKit on iOS and PdfRenderer on Android.
///
/// It throws a [NativeException]: `protected` when a password is missing or
/// wrong, `notFound` when there is no such file, `failed` when it is not a PDF,
/// and `unsupported` for what this phone cannot do.
abstract interface class PaperReader {
  /// The pages are counted from 1. Whoever opens has to close.
  Future<({String id, int pages})> open(String path, {String? password});
  Future<String> text(String id, int page);

  /// A JPEG on white, with its longer side at most [maxSize].
  Future<Uint8List> picture(String id, int page, {required int maxSize});
  Future<void> close(String id);
}

/// [PaperReader] of a real phone.
final class NativePaperReader implements PaperReader {
  const NativePaperReader(this._native);

  final NativePapers _native;

  @override
  Future<({String id, int pages})> open(String path, {String? password}) async {
    final paper = await _native.open(path, password: password);
    return (id: paper.id, pages: paper.pages);
  }

  @override
  Future<String> text(String id, int page) => _native.text(id, page);

  @override
  Future<Uint8List> picture(String id, int page, {required int maxSize}) =>
      _native.picture(id, page, maxSize: maxSize);

  @override
  Future<void> close(String id) => _native.close(id);
}

final class PhonePapers implements Papers {
  const PhonePapers(this._reader, {required this._files});

  final PaperReader _reader;
  final TemporaryFiles _files;

  @override
  Future<Paper> open(
    String path, {
    String? password,
  }) => guard('open this PDF', () async {
    try {
      final (:id, :pages) = await _reader.open(path, password: password);
      return _PhonePaper(_reader, _files, id, pages);
    } on NativeException catch (error) {
      throw switch (error.code) {
        NativeErrorCode.protected => PhoneFailed(
          password == null
              ? 'This PDF needs a password.'
              : 'The password of this PDF is a different one.',
        ),
        NativeErrorCode.notFound => const PhoneFailed('There is no such file.'),
        NativeErrorCode.failed => const PhoneFailed(
          'This file is not a PDF, or it is damaged.',
        ),
        NativeErrorCode.unsupported when password != null => const PhoneFailed(
          'This phone cannot open a PDF with a password.',
        ),
        _ => error,
      };
    }
  });
}

final class _PhonePaper implements Paper {
  _PhonePaper(this._reader, this._files, this._id, this.pages);

  final PaperReader _reader;
  final TemporaryFiles _files;
  final String _id;

  /// Android can have one page open at a time.
  final Mutex _mutex = Mutex();
  bool _isClosed = false;

  @override
  final int pages;

  @override
  Future<String> text(int page) => guard('read this page', () async {
    try {
      return await _on(page, () => _reader.text(_id, page));
    } on NativeException catch (error) {
      if (error.code != NativeErrorCode.unsupported) rethrow;
      // Android before version 15.
      throw const PhoneFailed(
        'This phone cannot read the text of a PDF. It can only show the pages '
        'as pictures.',
      );
    }
  });

  @override
  Future<PhoneFile> picture(int page, {int maxSize = 1600}) =>
      guard('draw this page', () async {
        final bytes = await _on(
          page,
          () => _reader.picture(_id, page, maxSize: maxSize.clamp(64, 4096)),
        );
        final size = jpegSize(bytes);
        return PhoneFile(
          path: await _files.write(bytes, 'page-$page.jpg'),
          mimeType: 'image/jpeg',
          width: size?.width,
          height: size?.height,
        );
      });

  Future<T> _on<T>(int page, Future<T> Function() work) {
    if (page < 1 || page > pages) {
      throw PhoneFailed('This PDF has the pages 1 to $pages.');
    }
    return _mutex.run(() {
      if (_isClosed) throw const PhoneFailed('This PDF was closed.');
      return work();
    });
  }

  @override
  Future<void> close() => guard(
    'close this PDF',
    () => _mutex.run(() async {
      if (_isClosed) return;
      _isClosed = true;
      await _reader.close(_id);
    }),
  );
}
