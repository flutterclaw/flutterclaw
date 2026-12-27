import 'package:fc_client/fc_client.dart' show Live, LiveValue;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/state/live_watch.dart';

/// Counts who listens.
final class _Counted implements Live<int> {
  _Counted(int value) : _live = LiveValue(value);

  final LiveValue<int> _live;
  int listeners = 0;

  @override
  int get value => _live.value;
  set value(int next) => _live.value = next;

  @override
  Stream<int> get changes => Stream.multi((out) {
    listeners++;
    final subscription = _live.changes.listen(out.add);
    out.onCancel = () {
      listeners--;
      return subscription.cancel();
    };
  });
}

void main() {
  testWidgets('a widget follows what it watched in its last build', (
    tester,
  ) async {
    final a = _Counted(1);
    final b = _Counted(10);
    final which = LiveValue(true);
    var builds = 0;
    await tester.pumpWidget(
      LiveHost(
        child: Builder(
          builder: (context) {
            builds++;
            return Text(
              '${which.watch(context) ? a.watch(context) : b.watch(context)}',
              textDirection: TextDirection.ltr,
            );
          },
        ),
      ),
    );
    expect(find.text('1'), findsOneWidget);
    expect((a.listeners, b.listeners), (1, 0));

    a.value = 2;
    await tester.pump();
    await tester.pump();
    expect(find.text('2'), findsOneWidget);

    which.value = false;
    await tester.pump();
    await tester.pump();
    expect(find.text('10'), findsOneWidget);
    expect((a.listeners, b.listeners), (0, 1));

    final before = builds;
    a.value = 3;
    await tester.pump();
    await tester.pump();
    expect(builds, before);

    await tester.pumpWidget(const SizedBox());
    expect((a.listeners, b.listeners), (0, 0));
  });

  testWidgets('many widgets share one subscription', (tester) async {
    final live = _Counted(0);
    final shows = LiveValue(3);
    await tester.pumpWidget(
      LiveHost(
        child: Builder(
          builder: (context) => Column(
            children: [
              for (var i = 0; i < shows.watch(context); i++)
                Builder(
                  builder: (context) => Text(
                    '${live.watch(context)}',
                    textDirection: TextDirection.ltr,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    expect(live.listeners, 1);
    live.value = 5;
    await tester.pump();
    await tester.pump();
    expect(find.text('5'), findsNWidgets(3));
    shows.value = 0;
    await tester.pump();
    await tester.pump();
    expect(live.listeners, 0);
  });

  testWidgets('a part is built only when that part changes', (tester) async {
    final live = LiveValue((name: 'a', count: 0));
    var builds = 0;
    await tester.pumpWidget(
      LiveBuilder(
        live: live,
        select: (value) => value.name,
        builder: (context, name) {
          builds++;
          return Text(name, textDirection: TextDirection.ltr);
        },
      ),
    );
    live.value = (name: 'a', count: 1);
    await tester.pump();
    await tester.pump();
    expect(builds, 1);
    live.value = (name: 'b', count: 1);
    await tester.pump();
    await tester.pump();
    expect(find.text('b'), findsOneWidget);
    expect(builds, 2);
  });
}
