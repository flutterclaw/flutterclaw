import 'dart:typed_data';

import '../papers.g.dart';
import 'native_exception.dart';

/// Reads PDF files with what the phone brings: PDFKit on iOS, PdfRenderer on
/// Android. Pages are counted from 1.
abstract interface class NativePapers {
  /// Whoever opens has to [close].
  ///
  /// Fails with [NativeErrorCode.protected] when the password is missing or
  /// wrong, [NativeErrorCode.notFound] when there is no such file, and
  /// [NativeErrorCode.failed] when it is no PDF.
  Future<NativePaper> open(String path, {String? password});

  /// The text of a page, empty for a scan. Fails with
  /// [NativeErrorCode.unsupported] on Android before version 15, except on those
  /// from 12 on that got a newer reader with the system updates of Google Play.
  /// The same ones cannot use a password.
  Future<String> text(String id, int page);

  /// A JPEG on white. Its longer side has [maxSize] pixels, 4096 at most.
  Future<Uint8List> picture(String id, int page, {required int maxSize});

  Future<void> close(String id);
}

final class PlatformPapers implements NativePapers {
  PlatformPapers([PapersHostApi? api]) : _api = api ?? PapersHostApi();

  final PapersHostApi _api;

  @override
  Future<NativePaper> open(String path, {String? password}) =>
      calling(() => _api.open(path, password));

  @override
  Future<String> text(String id, int page) =>
      calling(() => _api.text(id, page));

  @override
  Future<Uint8List> picture(String id, int page, {required int maxSize}) =>
      calling(() => _api.picture(id, page, maxSize));

  @override
  Future<void> close(String id) => wishing(() => _api.close(id));
}
