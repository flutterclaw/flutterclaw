import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

const _beach = 'https://pictures.example/beach.jpg?w=8&h=6';
const _tower = 'https://city.example/tower.jpg';
const _tram = 'https://city.example/tram.jpg';
const _three =
    'Three places:\n\n![The beach]($_beach)\n\n'
    '![The tower]($_tower)\n![The tram]($_tram)\n\nWhich one?';

/// A text with pictures that come at once, except from `gone.example`.
class _Page extends StatelessWidget {
  const _Page(this.text, {this.free = const [], this.streaming = false});

  final String text;
  final List<String> free;
  final bool streaming;

  static final asked = <Uri>[];

  static ImageProvider _imageOf(Uri address) => switch (address.path) {
    _ when address.host == 'gone.example' => const _Gone(),
    '/tower.jpg' => _Counted(address, AgentHue.wing, const Size(300, 500)),
    '/tram.jpg' => _Counted(address, AgentHue.coral, const Size(900, 300)),
    _ => _Counted(address, AgentHue.lagoon, const Size(600, 400)),
  };

  @override
  Widget build(BuildContext context) => FcWebPictures(
    imageOf: _imageOf,
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(FcSpace.x4),
      child: FcMarkdown(
        text: text,
        streaming: streaming,
        pictures: {for (final address in free) Uri.parse(address)},
      ),
    ),
  );
}

class _Counted extends PaintedImage {
  const _Counted(this.address, super.hue, Size size) : super(size: size);

  final Uri address;

  @override
  ImageStreamCompleter loadImage(
    PaintedImage key,
    ImageDecoderCallback decode,
  ) {
    _Page.asked.add(address);
    return super.loadImage(key, decode);
  }
}

class _Gone extends ImageProvider<_Gone> {
  const _Gone();

  @override
  Future<_Gone> obtainKey(ImageConfiguration configuration) async => this;

  @override
  ImageStreamCompleter loadImage(_Gone key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(Future.error(const FormatException()));
}

void main() {
  setUp(() {
    imageCache.clear();
    _Page.asked.clear();
  });

  testWidgets('one tap loads all pictures of a text', (tester) async {
    await tester.pumpChat(const _Page('$_three\n\n![Again]($_tower)'));
    expect(_Page.asked, isEmpty);
    expect(find.text('3 images'), findsOneWidget);
    expect(find.text('pictures.example, city.example'), findsOneWidget);
    await tester.tap(find.text('Load all').first);
    await tester.pumpAndSettle();
    expect(find.text('Load all'), findsNothing);
    expect(_Page.asked.map((one) => '$one').toSet(), {_beach, _tower, _tram});
    expect(find.bySemanticsLabel('The beach, Image 1 of 3'), findsOneWidget);
  });

  testWidgets('those that need nobody are there at once', (tester) async {
    await tester.pumpChat(
      const _Page(
        '$_three\n\n![Else](https://evil.example/?q=1)',
        free: [_beach, _tower, _tram],
      ),
    );
    expect(_Page.asked, hasLength(3));
    expect(find.text('Else'), findsOneWidget);
    expect(find.text('evil.example'), findsOneWidget);
    expect(find.text('Load'), findsOneWidget);
  });

  testWidgets('nothing is loaded or asked while the text grows', (
    tester,
  ) async {
    final page = ValueNotifier(
      const _Page(_three, free: [_beach], streaming: true),
    );
    addTearDown(page.dispose);
    await tester.pumpChat(
      ValueListenableBuilder(
        valueListenable: page,
        builder: (context, page, _) => page,
      ),
    );
    expect(_Page.asked, isEmpty);
    expect(find.text('Load all'), findsNothing);
    expect(find.text('The beach'), findsOneWidget);
    page.value = const _Page(_three, free: [_beach, _tower, _tram]);
    await tester.pumpAndSettle();
    expect(_Page.asked, hasLength(3));
    expect(find.bySemanticsLabel('The beach, Image 1 of 3'), findsOneWidget);
  });

  testWidgets('a tap shows one on the whole screen', (tester) async {
    await tester.pumpChat(const _Page(_three, free: [_beach, _tower, _tram]));
    final tower = find.bySemanticsLabel('The tower, Image 2 of 3');
    await tester.ensureVisible(tower);
    await tester.pumpAndSettle();
    await tester.tap(tower);
    await tester.pumpAndSettle();
    expect(find.textContaining('2 of 3'), findsOneWidget);
  });

  testWidgets('one that is not there says so', (tester) async {
    await tester.pumpChat(
      const _Page(
        '![A cat](https://gone.example/cat.png)',
        free: ['https://gone.example/cat.png'],
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text("This image can't be shown"), findsOneWidget);
    expect(find.bySemanticsLabel('Open link'), findsOneWidget);
  });

  testWidgets('without anybody to fetch them they are links', (tester) async {
    await tester.pumpChat(const FcMarkdown(text: '![A cat]($_tower)'));
    expect(find.textContaining('A cat', findRichText: true), findsOneWidget);
    expect(find.text('Load'), findsNothing);
  });

  testWidgets('pictures', (tester) async {
    await tester.shootChat(
      'web_pictures',
      const _Page(
        '$_three\n\nAnd one alone:\n\n![The beach]($_beach)\n\nNot yet:\n\n'
        '![A cat](https://evil.example/cat.png?q=1)\n'
        '![A dog](https://other.example/dog.png)\n\nGone:\n\n'
        '![A bird](https://gone.example/bird.png)',
        free: [_beach, _tower, _tram, 'https://gone.example/bird.png'],
      ),
      looks: const [
        FcLook(DesignLanguage.cupertino),
        FcLook(DesignLanguage.material, brightness: Brightness.dark),
        FcLook(DesignLanguage.material, textScale: 2),
        FcLook(DesignLanguage.cupertino, direction: TextDirection.rtl),
      ],
    );
  });
}
