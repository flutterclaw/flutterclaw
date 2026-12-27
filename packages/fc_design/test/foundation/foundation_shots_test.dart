import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Pictures of the tokens: build/shots/foundation/*.png.
void main() {
  for (final look in FcLook.basics) {
    testWidgets('tokens ${look.name}', (tester) async {
      await tester.pumpFc(const _Tokens(), look: look);
      final file = await tester.shoot('foundation/tokens_${look.name}');
      expect(file.lengthSync(), greaterThan(10000));
    });
  }

  testWidgets('icons', (tester) async {
    for (final look in [FcLook.basics[0], FcLook.basics[3]]) {
      await tester.pumpFc(const _Icons(), look: look);
      await tester.shoot('foundation/icons_${look.name}');
    }
  });
}

class _Tokens extends StatelessWidget {
  const _Tokens();

  @override
  Widget build(BuildContext context) {
    final type = context.type;
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.all(FcSpace.x4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: FcSpace.x2,
        children: [
          Text('Good evening', style: type.hero),
          Text('Title', style: type.title),
          Text('Heading', style: type.heading),
          Text('Headline', style: type.headline),
          Text('Body: What does my day look like?', style: type.body),
          Text(
            'Callout: Checked your calendar',
            style: type.callout.copyWith(color: colors.textSecondary),
          ),
          Text('Footnote · 14:02', style: type.footnote),
          Text('rm -rf build/  # code', style: type.code),
          for (final hue in AgentHue.values)
            Builder(
              builder: (context) {
                final tint = colors.hue(hue);
                return Row(
                  spacing: FcSpace.x2,
                  children: [
                    Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(colors: tint.orb),
                      ),
                    ),
                    DecoratedBox(
                      decoration: ShapeDecoration(
                        color: tint.container,
                        shape: context.fc.shape.rounded(14),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        child: Text(
                          hue.name,
                          style: type.callout.copyWith(color: tint.onContainer),
                        ),
                      ),
                    ),
                    Text(
                      'Link',
                      style: type.callout.copyWith(color: tint.solid),
                    ),
                  ],
                );
              },
            ),
          Wrap(
            spacing: FcSpace.x2,
            runSpacing: FcSpace.x2,
            children: [
              for (final tone in FcTone.values)
                DecoratedBox(
                  decoration: ShapeDecoration(
                    color: colors.tone(tone).container,
                    shape: context.fc.shape.rounded(10),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(FcSpace.x2),
                    child: Text(
                      tone.name,
                      style: type.footnote.copyWith(
                        color: colors.tone(tone).onContainer,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Icons extends StatelessWidget {
  const _Icons();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(FcSpace.x2),
    child: Wrap(
      children: [
        for (final icon in FcIcon.values)
          SizedBox(
            width: 62,
            height: 54,
            child: Column(
              children: [
                FcIconView(icon),
                Text(
                  icon.name,
                  maxLines: 1,
                  style: context.type.micro.copyWith(fontSize: 8),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}
