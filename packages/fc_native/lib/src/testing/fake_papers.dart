import 'dart:typed_data';

import '../api/native_exception.dart';
import '../api/native_papers.dart';
import '../papers.g.dart';

/// A PDF that exists only in a test. [pages] are their texts.
typedef FakePaper = ({List<String> pages, String? password});

final class FakePapers implements NativePapers {
  /// By path.
  final Map<String, FakePaper> files = {};

  /// Whether the phone can read text, which old ones cannot.
  bool readsText = true;

  /// The paths of what is open, by id.
  final Map<String, String> opened = {};
  int _count = 0;

  /// What a picture of a page is made of: a JPEG of one pixel.
  static final Uint8List jpeg = Uint8List.fromList([
    ...[0xff, 0xd8, 0xff, 0xc0, 0, 11, 8, 0, 1, 0, 1, 1, 1, 0x11, 0],
    ...[0xff, 0xd9],
  ]);

  @override
  Future<NativePaper> open(String path, {String? password}) async {
    final file = files[path];
    if (file == null) {
      throw const NativeException(NativeErrorCode.notFound, 'No such file');
    }
    if (file.password != null && file.password != password) {
      throw const NativeException(NativeErrorCode.protected, 'Password');
    }
    final id = 'paper-${_count++}';
    opened[id] = path;
    return NativePaper(id: id, pages: file.pages.length);
  }

  String _page(String id, int page) {
    final pages = files[opened[id]]?.pages;
    if (pages == null || page < 1 || page > pages.length) {
      throw const NativeException(NativeErrorCode.notFound, 'No such page');
    }
    return pages[page - 1];
  }

  @override
  Future<String> text(String id, int page) async {
    if (!readsText) throw const NativeException.unsupported();
    return _page(id, page);
  }

  @override
  Future<Uint8List> picture(String id, int page, {required int maxSize}) async {
    _page(id, page);
    return jpeg;
  }

  @override
  Future<void> close(String id) async => opened.remove(id);
}
