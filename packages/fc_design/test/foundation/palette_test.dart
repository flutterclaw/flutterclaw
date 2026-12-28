import 'dart:io';
import 'dart:math' as math;

import 'package:fc_design/fc_design.dart';
import 'package:fc_design/src/app/wallpaper_scheme.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

double _contrast(Color a, Color b) {
  final first = a.computeLuminance();
  final second = b.computeLuminance();
  return (math.max(first, second) + 0.05) / (math.min(first, second) + 0.05);
}

void main() {
  const variants = [
    (Brightness.light, false),
    (Brightness.dark, false),
    (Brightness.light, true),
    (Brightness.dark, true),
  ];

  test('every hue can be read on the surfaces it is used on', () {
    for (final (brightness, strong) in variants) {
      final colors = FcColors.ios(brightness: brightness, highContrast: strong);
      for (final hue in AgentHue.values) {
        final tint = colors.hue(hue);
        final reason = '$hue $brightness strong=$strong';
        final text = strong ? 7.0 : 4.5;
        expect(
          _contrast(tint.solid, tint.onSolid),
          greaterThanOrEqualTo(text),
          reason: reason,
        );
        for (final surface in [colors.page, colors.groupedPage]) {
          expect(
            _contrast(tint.solid, surface),
            greaterThanOrEqualTo(text),
            reason: '$reason on $surface',
          );
        }
        expect(
          _contrast(tint.container, tint.onContainer),
          greaterThanOrEqualTo(7),
          reason: reason,
        );
        expect(tint.orb, hasLength(3), reason: reason);
      }
    }
  });

  test('text in the color of the app can be read on every page of Android', () {
    for (final (brightness, strong) in variants) {
      final colors = FcColors.material(
        fcBrandScheme(brightness, highContrast: strong),
        highContrast: strong,
      );
      for (final surface in [
        colors.page,
        colors.groupedPage,
        colors.card,
        if (brightness == Brightness.light) colors.raised,
      ]) {
        for (final ink in [
          colors.accent,
          for (final tone in FcTone.values) colors.tone(tone).ink,
        ]) {
          expect(
            _contrast(ink, surface),
            greaterThanOrEqualTo(4.5),
            reason: '$ink on $surface, $brightness strong=$strong',
          );
        }
      }
    }
  });

  test('every tone can be read as text and inside of its card', () {
    for (final (brightness, strong) in variants) {
      final colors = FcColors.ios(brightness: brightness, highContrast: strong);
      for (final tone in FcTone.values) {
        final shades = colors.tone(tone);
        final reason = '$tone $brightness strong=$strong';
        for (final surface in [colors.page, colors.card, colors.groupedPage]) {
          expect(
            _contrast(shades.ink, surface),
            greaterThanOrEqualTo(4.5),
            reason: reason,
          );
        }
        expect(
          _contrast(shades.solid, shades.onSolid),
          greaterThanOrEqualTo(4.5),
          reason: reason,
        );
        expect(
          _contrast(shades.container, shades.onContainer),
          greaterThanOrEqualTo(7),
          reason: reason,
        );
      }
    }
  });

  test('text roles keep their promise on both platforms', () {
    for (final (brightness, strong) in variants) {
      for (final colors in [
        FcColors.ios(brightness: brightness, highContrast: strong),
        FcColors.material(
          fcBrandScheme(brightness, highContrast: strong),
          highContrast: strong,
        ),
      ]) {
        final reason = '$brightness strong=$strong';
        for (final surface in [colors.page, colors.card, colors.groupedPage]) {
          expect(
            _contrast(colors.text, surface),
            greaterThanOrEqualTo(7),
            reason: reason,
          );
          expect(
            _contrast(colors.textSecondary, surface),
            greaterThanOrEqualTo(4.5),
            reason: reason,
          );
        }
        expect(
          _contrast(colors.accent, colors.onAccent),
          greaterThanOrEqualTo(4.5),
          reason: reason,
        );
      }
    }
  });

  test('everything can be read on the card that waits, with any wallpaper', () {
    // Nothing, blue, green, yellow, red.
    for (final seed in [null, 0xFF4B7BEC, 0xFF3E8E41, 0xFF8A7A00, 0xFFB3403A]) {
      for (final (brightness, strong) in variants) {
        final colors = FcColors.material(
          fcAndroidScheme(
            {'accent1_500': ?seed},
            brightness,
            highContrast: strong,
          ),
          highContrast: strong,
        );
        final ground = colors.waiting;
        final roles = colors.onWaiting;
        for (final (name, ink) in [
          ('text', roles.text),
          ('second text', roles.textSecondary),
          ('accent', roles.accent),
          ('danger', roles.tone(FcTone.danger).ink),
        ]) {
          expect(
            _contrast(ink, ground),
            greaterThanOrEqualTo(4.5),
            reason: '$name $brightness strong=$strong wallpaper=$seed',
          );
        }
        expect(
          _contrast(roles.text, roles.fill),
          greaterThanOrEqualTo(4.5),
          reason: 'button $brightness strong=$strong wallpaper=$seed',
        );
      }
    }
  });

  test('grays and failures of Android fit any wallpaper', () {
    for (final seed in [null, 0xFF4B7BEC, 0xFF3E8E41, 0xFF8A7A00, 0xFFC8506A]) {
      for (final (brightness, strong) in variants) {
        final scheme = fcAndroidScheme(
          {'accent1_500': ?seed},
          brightness,
          highContrast: strong,
        );
        final colors = FcColors.material(scheme, highContrast: strong);
        final reason = '$brightness strong=$strong wallpaper=$seed';
        final gray = colors.tone(FcTone.neutral);
        expect(gray.container, scheme.surfaceContainerHighest, reason: reason);
        expect(
          _contrast(gray.ink, gray.container),
          greaterThanOrEqualTo(4.5),
          reason: reason,
        );
        expect(
          _contrast(gray.onContainer, gray.container),
          greaterThanOrEqualTo(7),
          reason: reason,
        );

        final failed = colors.tone(FcTone.danger);
        expect(
          _contrast(failed.onContainer, failed.container),
          greaterThanOrEqualTo(7),
          reason: reason,
        );
        expect(
          _contrast(failed.ink, failed.container),
          greaterThanOrEqualTo(3),
          reason: reason,
        );
        if (brightness == Brightness.light && !strong) {
          expect(
            _contrast(failed.container, colors.groupedPage),
            greaterThan(1.08),
            reason: reason,
          );
        }
      }
    }
  });

  test('an agent without a stored hue always gets the same one', () {
    expect(AgentHue.parse('coral', seed: 'x'), AgentHue.coral);
    expect(AgentHue.parse('plaid', seed: 'vera'), AgentHue.forSeed('vera'));
    expect(AgentHue.parse(null, seed: 'vera'), AgentHue.forSeed('vera'));
    // Written down: a change would recolor the agents of every user.
    expect(AgentHue.forSeed('default'), AgentHue.lime);
    final used = {for (var i = 0; i < 200; i++) AgentHue.forSeed('agent-$i')};
    expect(used, hasLength(AgentHue.values.length - 1));
    expect(used, isNot(contains(AgentHue.graphite)));
  });

  test('the generated palette is up to date', () {
    final flutter = Platform.resolvedExecutable.split('/bin/cache/').first;
    final result = Process.runSync('$flutter/bin/cache/dart-sdk/bin/dart', [
      'run',
      'tool/gen_palette.dart',
      '--check',
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
  });
}
