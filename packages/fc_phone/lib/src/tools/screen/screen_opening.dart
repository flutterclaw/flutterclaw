import 'package:collection/collection.dart';
import 'package:fc_runtime/fc_runtime.dart' show ScreenReach;

import '../../phone/ability.dart';
import '../../phone/everyday.dart';
import '../../phone/screen_control.dart' show ScreenKey, ScreenView;
import '../everyday/web_address.dart';
import '../phone_tool.dart';
import '../support/output.dart';
import 'agent_chats.dart';
import 'protected_apps.dart';
import 'screen_deal.dart';
import 'screen_reach.dart';
import 'screen_session.dart';
import 'screen_shade.dart';

/// What a call of `open_app` is about.
final class ScreenOpening {
  const ScreenOpening._(this.names, this.found, this.link, this.people);

  /// Finds the apps that [args] name.
  static Future<ScreenOpening> of(ToolRequest request, Arguments args) async {
    final names = namesIn(args);
    final link = linkIn(args);
    final apps = await listed(request);
    if (isCurrent(names)) {
      if (link != null) throw const PhoneToolError('Name the app for "url".');
      if (peopleIn(args).isNotEmpty) {
        throw const PhoneToolError('Name the app for "people".');
      }
      return ScreenOpening._(names, const [], null, const []);
    }
    return ScreenOpening._(
      names,
      [for (final name in names) _find(apps, name)],
      link,
      peopleIn(args),
    );
  }

  static const int _most = 8;

  /// What the model calls them, the one to open first.
  final List<String> names;

  /// Empty for the app that is in front.
  final List<PhoneApp> found;

  /// The page to open in the first of them.
  final Uri? link;

  /// To whom the agent wants to write in them.
  final List<String> people;

  /// The chats where it can do so without another question.
  Iterable<String> targetsWithout(AgentChats agentChats) => [
    for (final app in toWriteIn(found))
      for (final who in people)
        if (!agentChats.isOne(app.id, who)) ScreenDeal.targetOf(app.id, who),
  ];

  static List<String> peopleIn(Arguments args) => {
    for (final who
        in args.texts('people', max: 5, maxLength: 100) ?? const <String>[])
      if (who.trim().isNotEmpty) oneLineOf(who, 100),
  }.toList();

  /// Those of [apps] in which somebody can be written to, as far as known.
  static List<PhoneApp> toWriteIn(List<PhoneApp> apps) {
    final chats = [
      for (final app in apps)
        if (reachOf(app) == ScreenReach.chats) app,
    ];
    return chats.isEmpty ? apps : chats;
  }

  /// Opens the first app, which the user must have allowed before, and waits
  /// until it shows something.
  Future<void> go(ScreenSession control, ToolRequest request) async {
    final id = found.first.id;
    await control.undisturbed(
      request.cancel,
      () => switch (link) {
        null when isQuickSettings(names.first) => control.screen.press(
          ScreenKey.quickSettings,
        ),
        null => openAgain(id, control, request),
        final link => control.screen.openLink(id, link),
      },
    );
    await control.arrive(request.cancel, id);
  }

  /// Brings the app [id] to the front, where it was left.
  static Future<void> openAgain(
    String id,
    ScreenSession control,
    ToolRequest request,
  ) => id == screenShade.id
      ? control.screen.press(ScreenKey.notifications)
      : request.phone.apps.open(appOfPage(id));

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
    'venmo', 'cashapp', 'pix', 'alipay', 'alipays', 'weixin', 'payto', //
    'gpay', 'tez', 'phonepe', 'paytmmp', 'bhim', 'swish', 'twint', 'mbway',
    'revolut', 'bizum', 'monero', 'dogecoin', 'bitcoincash', 'solana', 'lnurlp',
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
  static Future<List<PhoneApp>> listed(
    ToolRequest request, {
    bool isAll = false,
  }) async {
    if (!request.phone.abilities.contains(PhoneAbility.apps)) return const [];
    await request.need(PhoneAbility.apps);
    return withPages(await request.wait(request.phone.apps.list(isAll: isAll)));
  }

  /// What [view] has in front, as far as [apps] know it.
  static PhoneApp inFront(ScreenView view, List<PhoneApp> apps) {
    final app = apps.where((app) => app.id == view.appId).firstOrNull;
    final care = view.cares[view.appId] ?? app?.care;
    return PhoneApp(
      id: view.appId,
      // The settings call their guarded pages like themselves.
      name: view.appId.contains('#') ? app?.name ?? view.app : view.app,
      isProtected: app?.isProtected ?? false,
      isBrowser: app?.isBrowser ?? true,
      isMessenger: app?.isMessenger ?? false,
      care: care,
    );
  }

  /// What has to be allowed on the phone for [apps].
  static Map<String, String> allowing(Iterable<PhoneApp> apps) => {
    for (final app in apps) ...{
      // One gets to these pages only through the others.
      if (app.id == settingsOfRights.id) appOfPage(app.id): app.name,
      app.id: app.name,
    },
  };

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
  if (isShade(name)) return screenShade;
  final words = RegExp(
    '(?<![\\p{L}\\p{N}])${RegExp.escape(name.toLowerCase())}(?![\\p{L}\\p{N}])',
    unicode: true,
  );
  return apps
      .where((app) => words.hasMatch(app.name.toLowerCase()))
      .singleOrNull;
}
