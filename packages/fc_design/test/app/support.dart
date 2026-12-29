import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const phone = Size(402, 874);
const phonePadding = EdgeInsets.only(top: 62, bottom: 34);
const glass = FcLook(DesignLanguage.glass, size: phone, padding: phonePadding);

/// Like [glass], with animations.
const moving = FcLook(
  DesignLanguage.glass,
  size: phone,
  padding: phonePadding,
  reduceMotion: false,
);
const cupertino = FcLook(
  DesignLanguage.cupertino,
  size: phone,
  padding: phonePadding,
);
const material = FcLook(
  DesignLanguage.material,
  size: Size(412, 892),
  padding: EdgeInsets.only(top: 40, bottom: 24),
);

/// Like [cupertino] and [material], with animations.
const movingCupertino = FcLook(
  DesignLanguage.cupertino,
  size: phone,
  padding: phonePadding,
  reduceMotion: false,
);
const movingMaterial = FcLook(
  DesignLanguage.material,
  size: Size(412, 892),
  padding: EdgeInsets.only(top: 40, bottom: 24),
  reduceMotion: false,
);

/// What the app told the bars of the system.
extension ChromeCalls on List<MethodCall> {
  List<Map<Object?, Object?>> get updates => [
    for (final call in this)
      if (call.method == 'update') call.arguments as Map<Object?, Object?>,
  ];

  Map<Object?, Object?> get shell =>
      updates.last['shell']! as Map<Object?, Object?>;

  List<Map<Object?, Object?>> get columns =>
      (updates.last['columns'] as List<Object?>? ?? const [])
          .cast<Map<Object?, Object?>>();
}

extension AppTester on WidgetTester {
  /// Where a screen reader finds [node] in the window.
  Rect placeOnScreen(SemanticsNode node) {
    var place = node.rect;
    for (SemanticsNode? at = node; at != null; at = at.parent) {
      if (at.transform case final transform?) {
        place = MatrixUtils.transformRect(transform, place);
      }
    }
    final pixels = view.devicePixelRatio;
    return Rect.fromLTRB(
      place.left / pixels,
      place.top / pixels,
      place.right / pixels,
      place.bottom / pixels,
    );
  }

  /// Starts [home] on iOS 26 and returns what is sent to the bars.
  Future<List<MethodCall>> pumpGlass(Widget home, {FcLook look = glass}) async {
    await pumpFcApp(home: home, look: look);
    return glassSystem();
  }

  /// Delivers [method] like the platform does.
  Future<void> fromBars(String method, [Map<String, Object?>? arguments]) =>
      _send('ai.flutterclaw/design/chrome', method, arguments);

  Future<void> fromSystem(String method, [Map<String, Object?>? arguments]) =>
      _send('ai.flutterclaw/design/system', method, arguments);

  Future<void> _send(
    String channel,
    String method,
    Map<String, Object?>? arguments,
  ) async {
    await binding.defaultBinaryMessenger.handlePlatformMessage(
      channel,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall(method, arguments),
      ),
      (_) {},
    );
    await pump();
  }

  /// Gives the window another size, as when a phone is turned or unfolded.
  Future<void> resizeTo(
    Size size, [
    EdgeInsets padding = EdgeInsets.zero,
  ]) async {
    final edges = FakeViewPadding(
      left: padding.left * 2,
      top: padding.top * 2,
      right: padding.right * 2,
      bottom: padding.bottom * 2,
    );
    view
      ..physicalSize = size * 2
      ..padding = edges
      ..viewPadding = edges;
    await pump();
    await pumpAndSettle();
  }

  Future<void> raiseKeyboard(double height) async {
    final bottom = view.viewPadding.bottom;
    view
      ..viewInsets = FakeViewPadding(bottom: height * 2)
      ..padding = FakeViewPadding(
        top: view.viewPadding.top,
        bottom: height * 2 >= bottom ? 0 : bottom - height * 2,
      );
    await pump();
  }
}

/// A list of numbered rows with a title.
class NumbersPage extends StatelessWidget {
  const NumbersPage({
    this.title = 'Numbers',
    this.largeTitle = true,
    this.items = const [],
    this.bottom,
    this.onRefresh,
    this.primaryAction,
    this.count = 60,
    super.key,
  });

  final String title;
  final bool largeTitle;
  final List<FcBarItem> items;
  final Widget? bottom;
  final Future<void> Function()? onRefresh;
  final FcBarItem? primaryAction;
  final int count;

  @override
  Widget build(BuildContext context) => FcPage(
    title: title,
    largeTitle: largeTitle,
    items: items,
    bottom: bottom,
    onRefresh: onRefresh,
    primaryAction: primaryAction,
    slivers: [
      SliverList.builder(
        itemCount: count,
        itemBuilder: (context, index) =>
            SizedBox(height: 60, child: Text('Row $index')),
      ),
    ],
  );
}
