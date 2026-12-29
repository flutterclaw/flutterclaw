import 'package:fc_core/fc_core.dart' show Phrases;

import '../../phone/everyday.dart';
import '../phone_tool.dart';
import '../support/card.dart' show quoted;
import '../support/output.dart';

/// Why no agent ever sees or touches an app, whatever the user allows, or null.
///
/// The words complete "… is not for agents: ". Only what would let an agent lift
/// its own limits is among them. About every other app the user decides, and
/// about those with an [AppCare] by name.
String? reasonToProtect(String appId) {
  final id = appId.toLowerCase();
  if (id.startsWith('ai.flutterclaw')) {
    return 'an agent must not answer its own requests or change its limits';
  }
  return id == 'com.android.keyguard' ? 'the lock is only for the user' : null;
}

bool isProtected(PhoneApp app) =>
    app.isProtected || reasonToProtect(app.id) != null;

/// [app] is what the phone knows about it, if anything.
void refuseProtected(String appId, String name, [PhoneApp? app]) {
  final reason =
      reasonToProtect(appId) ??
      (app?.isProtected ?? false ? 'the phone keeps it for the user' : null);
  if (reason == null) return;
  throw PhoneToolError(
    '${oneLineOf(name, 60)} is not for agents: $reason. Tell the user what '
    'they can do there themselves.',
    wasExecuted: true,
  );
}

/// What can happen with an app like [name], for the card on which its user
/// allows it.
String explainCare(Phrases say, String name, AppCare care) {
  final names = {'app': quoted(name)};
  return switch (care) {
    AppCare.rights => say(
      '{app} decides what apps may do and how this phone is protected. You are '
      'asked before the agent changes something there.',
      names,
    ),
    AppCare.installs => say(
      '{app} installs and removes apps. You are asked each time before that '
      'happens.',
      names,
    ),
    AppCare.secrets => say(
      '{app} holds passwords or codes. The agent, and the model it uses, can '
      'read those that are on the screen. You are asked before it uncovers one.',
      names,
    ),
    AppCare.money => say(
      '{app} is about your money. The agent can read what is there. You are '
      'asked each time before it pays or confirms something.',
      names,
    ),
    AppCare.commands => say(
      '{app} runs commands on this phone. The agent can run any command there, '
      'and you are not asked about each one.',
      names,
    ),
  };
}

/// The apps that stood on the cards of calls that are not carried out yet.
///
/// Whoever allows an app with an [AppCare] must have read its name. A call that
/// finds another one than its card said does nothing.
final class NamedApps {
  static const int _most = 20;

  final Map<String, Set<String>> _shown = {};

  void show(String? callId, Iterable<PhoneApp> apps) {
    if (callId == null) return;
    _shown[callId] = {for (final app in apps) app.id};
    if (_shown.length > _most) _shown.remove(_shown.keys.first);
  }

  /// Takes back what the card of [callId] named and throws when one of [apps]
  /// had to be on it.
  void check(String? callId, Iterable<PhoneApp> apps) {
    final shown = _shown.remove(callId) ?? const <String>{};
    for (final app in apps) {
      refuseProtected(app.id, app.name, app);
      if (shown.contains(app.id) || shown.isEmpty && app.care == null) continue;
      throw PhoneToolError(
        'The user decides about ${oneLineOf(app.name, 60)} by name, and it was '
        'not on what they were asked. Nothing was done there. Do the same call '
        'again, so that they are asked about it.',
        wasExecuted: true,
      );
    }
  }
}
