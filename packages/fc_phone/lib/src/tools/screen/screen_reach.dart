import 'package:fc_runtime/fc_runtime.dart' show ScreenReach;

import '../../phone/everyday.dart';

/// Whom an agent that operates [app] could pass itself off as. Null is an app
/// the phone does not list, about which nothing is known.
///
/// What the phone says counts, and names count as well: a browser that calls
/// itself something else is still a browser, and a program without a page for
/// links can still be a terminal.
ScreenReach reachOf(PhoneApp? app) {
  if (app == null || app.isBrowser) return ScreenReach.programs;
  // Whoever gives rights or runs commands can do everything a program can.
  if (app.care == AppCare.rights || app.care == AppCare.commands) {
    return ScreenReach.programs;
  }
  final name = '${app.id} ${app.name}'.toLowerCase();
  if (_programs.hasMatch(name)) return ScreenReach.programs;
  return app.isMessenger || _chats.hasMatch(name)
      ? ScreenReach.chats
      : ScreenReach.nobody;
}

/// The messengers in which the user can talk to agents, and the notifications,
/// where one can answer to them.
final RegExp _chats = RegExp(
  r'com\.android\.systemui|telegram|whatsapp|securesms|\bsignal\b|\bmolly|discord|slack',
);

/// Browsers, clients of agents, and what carries out more than one touch at a
/// time: terminals, other computers, automations.
final RegExp _programs = RegExp(
  r'browser|chrom(?:e|ium)|firefox|fennec|fenix|\bbrave|\bopera|vivaldi|'
  r'duckduckgo|\bedge\b|emmx|terminal|termux|\bssh|connectbot|\bvnc|anydesk|'
  r'teamviewer|rustdesk|remote ?desktop|\brdc|tasker|macrodroid|automate|'
  r'automation|hermes|openclaw',
);
