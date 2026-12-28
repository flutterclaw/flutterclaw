import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/parts/timely.dart';

void main() {
  late int builds;
  setUp(() => builds = 0);

  final timely = Timely(
    staleAfter: () => const Duration(minutes: 1),
    builder: (context) {
      builds++;
      return const SizedBox();
    },
  );

  testWidgets('is not built when its page goes out of sight, and is right when '
      'it comes back', (tester) async {
    Future<void> show({required bool isSeen}) =>
        tester.pumpWidget(TickerMode(enabled: isSeen, child: timely));
    await show(isSeen: true);
    expect(builds, 1);
    await tester.pump(const Duration(minutes: 1));
    expect(builds, 2);

    await show(isSeen: false);
    await tester.pump(const Duration(minutes: 5));
    expect(builds, 2);

    await show(isSeen: true);
    expect(builds, 3);
    await tester.pump(const Duration(minutes: 1));
    expect(builds, 4);
  });

  testWidgets('follows the page that it is moved to', (tester) async {
    final moved = KeyedSubtree(key: GlobalKey(), child: timely);
    Future<void> show({required bool isInFirst}) => tester.pumpWidget(
      Column(
        children: [
          TickerMode(
            enabled: true,
            child: isInFirst ? moved : const SizedBox(),
          ),
          TickerMode(
            enabled: false,
            child: isInFirst ? const SizedBox() : moved,
          ),
        ],
      ),
    );
    await show(isInFirst: true);
    await show(isInFirst: false);
    final before = builds;
    await tester.pump(const Duration(minutes: 5));
    expect(builds, before);
    await show(isInFirst: true);
    await tester.pump(const Duration(minutes: 1));
    expect(builds, greaterThan(before));
  });
}
