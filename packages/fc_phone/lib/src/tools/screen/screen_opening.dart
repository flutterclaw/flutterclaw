import 'package:collection/collection.dart';
import 'package:fc_runtime/fc_runtime.dart' show ScreenReach;

import '../../phone/ability.dart';
import '../../phone/everyday.dart';
import '../everyday/web_address.dart';
import '../phone_tool.dart';
import '../support/output.dart';
import 'protected_apps.dart';
import 'screen_reach.dart';
import 'screen_session.dart';

/// What a call of `open_app` is about.
final class ScreenOpening {
  const ScreenOpening._(this.names, this.found, this.link);

  /// Finds the apps that [args] name.
  static Future<ScreenOpening> of(ToolRequest request, Arguments args) async {
    final names = namesIn(args);
    final link = linkIn(args);
    final apps = await listed(request);
    if (isCurrent(names)) {
      if (link != null) throw const PhoneToolError('Name the app for "url".');
      return ScreenOpening._(names, const [], null);
    }
    return ScreenOpening._(names, [
      for (final name in names) _find(apps, name),
    ], link);
  }

  static const int _most = 8;

  /// What the model calls them, the one to open first.
  final List<String> names;

  /// Empty for the app that is in front.
  final List<PhoneApp> found;

  /// The page to open in the first of them.
  final Uri? link;

  /// Opens the first app, which the user must have allowed before, and waits
  /// until it shows something.
  Future<void> go(ScreenSession control, ToolRequest request) async {
    final id = found.first.id;
    await control.undisturbed(
      request.cancel,
      () => switch (link) {
        null => request.phone.apps.open(id),
        final link => control.screen.openLink(id, link),
      },
    );
    await control.arrive(request.cancel, id);
  }

  static Uri? linkIn(Arguments args) {
    final text = args.text('url', max: 2000);
    if (text == null) return null;
    final link = webAddress(text);
    // Such as `upi://pay`, which opens what pays with everything filled in.
    if (_paying.contains(link.scheme.toLowerCase())) {
      throw const PhoneToolError('The user pays themselves.');
    }
    return link;
  }

  static const Set<String> _paying = {
    'upi', 'bitcoin', 'ethereum', 'lightning', 'litecoin', 'paypal', //
    'venmo', 'cashapp', 'pix', 'alipay', 'alipays', 'weixin',
  };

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
    if (appNamed(apps, name) case final app?) {
      refuseProtected(app.id, app.name, app);
      return app;
    }
    final exact = appsNamed(apps, name);
    final near = [
      for (final app in exact.isNotEmpty ? exact : apps)
        if (!isProtected(app) && app.name.toLowerCase().contains(wanted)) app,
    ];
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

/// The app that is meant with [name]: the only one that is called so, or the
/// only one with these words in its name. Null when it could be another one.
///
/// The card and the call both ask this, so that the user reads which app it is.
PhoneApp? appNamed(List<PhoneApp> apps, String name) {
  final exact = appsNamed(apps, name);
  if (exact.isNotEmpty) return exact.singleOrNull;
  final words = RegExp(
    '(?<![\\p{L}\\p{N}])${RegExp.escape(name.toLowerCase())}(?![\\p{L}\\p{N}])',
    unicode: true,
  );
  return apps
      .where((app) => words.hasMatch(app.name.toLowerCase()))
      .singleOrNull;
}
