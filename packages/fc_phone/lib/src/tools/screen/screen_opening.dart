import 'package:fc_runtime/fc_runtime.dart' show ScreenReach;

import '../../phone/ability.dart';
import '../../phone/everyday.dart';
import '../phone_tool.dart';
import '../support/output.dart';
import 'protected_apps.dart';
import 'screen_reach.dart';

/// What a call of `open_app` is about.
final class ScreenOpening {
  const ScreenOpening._(this.names, this.found);

  /// Finds the apps that [request] names.
  static Future<ScreenOpening> of(ToolRequest request) async {
    final names = namesIn(request.arguments);
    final apps = await listed(request);
    if (isCurrent(names)) return ScreenOpening._(names, const []);
    return ScreenOpening._(names, [
      for (final name in names) _find(apps, name),
    ]);
  }

  static const int _most = 8;

  /// What the model calls them, the one to open first.
  final List<String> names;

  /// Empty for the app that is in front.
  final List<PhoneApp> found;

  ScreenReach get reach => found
      .map(reachOf)
      .fold(ScreenReach.nobody, (a, b) => a.index >= b.index ? a : b);

  static bool isCurrent(List<String> names) =>
      names.length == 1 && names.single.toLowerCase() == 'current';

  static List<String> namesIn(Arguments args) {
    final names = {
      ?args.text('app', max: 100),
      ...?args.texts('apps', max: _most, maxLength: 100),
    };
    if (names.isEmpty) throw const PhoneToolError('"app" is missing.');
    if (names.length > 1 &&
        names.any((name) => name.toLowerCase() == 'current')) {
      throw const PhoneToolError('Give the names of the apps, not "current".');
    }
    return names.toList();
  }

  /// All apps of the phone, also those that are not for agents.
  static Future<List<PhoneApp>> listed(ToolRequest request) async {
    if (!request.phone.abilities.contains(PhoneAbility.apps)) return const [];
    await request.need(PhoneAbility.apps);
    return request.wait(request.phone.apps.list());
  }

  static PhoneApp _find(List<PhoneApp> apps, String name) {
    final wanted = name.toLowerCase();
    final exact = appsNamed(apps, name);
    if (exact.length == 1) {
      refuseProtected(exact.single.id, exact.single.name, exact.single);
      return exact.single;
    }
    final near = [
      for (final app in exact.isNotEmpty ? exact : apps)
        if (!isProtected(app) && app.name.toLowerCase().contains(wanted)) app,
    ];
    // The name of the app is what the user allowed, so nothing is guessed.
    throw PhoneToolError(
      near.isEmpty
          ? 'There is no app "${oneLineOf(name, 60)}" on this phone. The '
                'action apps lists them.'
          : 'Which one? ${[for (final app in near.take(8)) '${oneLineOf(app.name, 60)} (${app.id})'].join(', ')}. '
                'Give the exact name or what is in brackets.',
      // Names are the words of whoever made the app.
      wasExecuted: near.isNotEmpty,
    );
  }

  static bool isProtected(PhoneApp app) =>
      app.isProtected || reasonToProtect(app.id) != null;

  /// [app] is what the phone knows about it, if anything.
  static void refuseProtected(String appId, String name, [PhoneApp? app]) {
    final reason =
        reasonToProtect(appId) ??
        (app?.isProtected ?? false
            ? 'it handles money, passwords or permissions'
            : null);
    if (reason == null) return;
    throw PhoneToolError(
      '${oneLineOf(name, 60)} is not for agents: $reason. Tell the user what '
      'they can do there themselves.',
      wasExecuted: true,
    );
  }
}

/// The apps that are called [name] or have it as their id.
List<PhoneApp> appsNamed(List<PhoneApp> apps, String name) {
  final wanted = name.toLowerCase();
  return [
    for (final app in apps)
      if (app.id.toLowerCase() == wanted || app.name.toLowerCase() == wanted)
        app,
  ];
}
