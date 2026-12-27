import 'package:fc_design/src/material/own_layer.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final before in [true, false]) {
    testWidgets('can change from $before before it is painted', (tester) async {
      Widget stage({required bool enabled, required bool shown}) =>
          Directionality(
            textDirection: TextDirection.ltr,
            child: Offstage(
              offstage: !shown,
              child: OwnLayer(enabled: enabled, child: const Text('Orb')),
            ),
          );
      await tester.pumpWidget(stage(enabled: before, shown: false));
      await tester.pumpWidget(stage(enabled: !before, shown: false));
      await tester.pumpWidget(stage(enabled: !before, shown: true));
      expect(tester.takeException(), isNull);
      final layer = tester.renderObject<RenderOwnLayer>(find.byType(OwnLayer));
      final picture = layer.picture(1);
      expect(picture == null, before);
      picture?.dispose();
    });
  }
}
