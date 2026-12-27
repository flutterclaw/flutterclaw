import '../phone/papers.dart';
import '../phone/phone_error.dart';
import '../phone/pictures.dart';
import 'fake_control.dart';

/// A PDF file as a test describes it.
final class FakeDocument {
  const FakeDocument(this.pages, {this.password});

  /// The text of each page. Empty for a page that is a picture.
  final List<String> pages;
  final String? password;
}

/// Opens the documents a test put into [documents].
final class FakePapers implements Papers {
  FakePapers(this._control);

  final FakeControl _control;

  /// By path, or by the name of the file alone.
  final Map<String, FakeDocument> documents = {};

  /// Documents that are open.
  int openCount = 0;

  @override
  Future<Paper> open(String path, {String? password}) async {
    await _control.enter('papers.open', arguments: {'path': path});
    final document =
        documents[path] ?? documents[path.split('/').last] ?? _unknown();
    if (document.password != null && document.password != password) {
      throw const PhoneFailed('The PDF needs a password.');
    }
    openCount++;
    return _FakePaper(this, document);
  }

  static FakeDocument _unknown() =>
      throw const PhoneFailed('This is not a PDF that can be opened.');
}

final class _FakePaper implements Paper {
  _FakePaper(this._papers, this._document);

  final FakePapers _papers;
  final FakeDocument _document;
  bool _closed = false;

  @override
  int get pages => _document.pages.length;

  @override
  Future<String> text(int page) async {
    await _papers._control.enter('paper.text', arguments: {'page': page});
    return _document.pages[_index(page)];
  }

  @override
  Future<PhoneFile> picture(int page, {int maxSize = 1600}) async {
    await _papers._control.enter('paper.picture', arguments: {'page': page});
    _index(page);
    return _papers._control.file(
      const [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a],
      name: 'page$page.png',
      mimeType: 'image/png',
      width: maxSize * 3 ~/ 4,
      height: maxSize,
    );
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _papers.openCount--;
  }

  int _index(int page) {
    if (_closed) throw const PhoneFailed('The PDF is closed.');
    if (page < 1 || page > pages) throw PhoneFailed('There is no page $page.');
    return page - 1;
  }
}
