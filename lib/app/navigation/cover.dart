import 'package:fc_client/fc_client.dart' show ChatRef;
import 'package:flutter/foundation.dart' show immutable;

import 'spot.dart';

/// Something that lies over the whole app until it is closed: settings, a task
/// with a beginning and an end, voice.
///
/// Like a [Spot], it has a [name] and [arguments] for links.
@immutable
sealed class Cover {
  const Cover();

  /// Null for something this version does not know.
  static Cover? parse(String name, List<String> arguments, List<Spot> trail) =>
      switch ((name, arguments)) {
        ('settings', []) => SettingsCover(trail),
        ('search', []) => const SearchCover(),
        ('welcome', []) => const WelcomeCover(),
        ('server-mode', []) => const ServerModeCover(),
        ('add-account', []) => const AddAccountCover(),
        ('add-account', [final provider]) => AddAccountCover(provider),
        ('add-machine', []) => const AddMachineCover(),
        ('add-machine', [final input]) => AddMachineCover(input),
        ('move-machine', [final machine]) => MoveMachineCover(machine),
        ('move-machine', [final machine, final input]) => MoveMachineCover(
          machine,
          input,
        ),
        ('sign-in-again', [final machine]) => SignInAgainCover(machine),
        ('new-agent', []) => const NewAgentCover(),
        ('find-skills', [final agent]) => FindSkillsCover(agent),
        ('edit-routine', []) => const RoutineCover(),
        ('edit-routine', [final machine, final id]) => RoutineCover(
          machineId: machine,
          routineId: id,
        ),
        ('talk', [final machine, final agent, final chat]) => TalkCover(
          ChatRef(machineId: machine, agentId: agent, chatId: chat),
        ),
        _ => null,
      };

  String get name;
  List<String> get arguments => const [];

  /// The pages opened inside of it.
  List<Spot> get trail => const [];

  /// The same with another [trail]. Only [SettingsCover] has one.
  Cover withTrail(List<Spot> trail) => this;

  /// Whether it comes back when the system has ended the app in the meantime.
  /// Tasks start over, or are gone.
  bool get isRestored => false;

  @override
  bool operator ==(Object other) =>
      other is Cover &&
      other.name == name &&
      _isSame(other.arguments, arguments) &&
      _isSame(other.trail, trail);

  static bool _isSame(List<Object> a, List<Object> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hash(name, Object.hashAll(arguments), Object.hashAll(trail));

  @override
  String toString() => [name, ...arguments, ...trail].join(' ');
}

final class SettingsCover extends Cover {
  const SettingsCover([this.trail = const []]);

  @override
  final List<Spot> trail;

  @override
  String get name => 'settings';

  @override
  Cover withTrail(List<Spot> trail) => SettingsCover(trail);

  @override
  bool get isRestored => true;
}

/// Search on Android, where it is not a destination.
final class SearchCover extends Cover {
  const SearchCover();

  @override
  String get name => 'search';
}

/// The first start.
final class WelcomeCover extends Cover {
  const WelcomeCover();

  @override
  String get name => 'welcome';
}

/// A phone that is left with its screen on and almost black. On an iPhone this is
/// how its agents answer all the time.
final class ServerModeCover extends Cover {
  const ServerModeCover();

  @override
  String get name => 'server-mode';

  /// Nobody may be there to open it again.
  @override
  bool get isRestored => true;
}

/// Connects a company whose models the phone can use. Without [providerId] the
/// user chooses one.
final class AddAccountCover extends Cover {
  const AddAccountCover([this.providerId]);

  final String? providerId;

  @override
  String get name => 'add-account';

  @override
  List<String> get arguments => [?providerId];
}

/// Connects a machine. [input] is an address, a link or a code that was scanned
/// or opened; it may contain a key, so it is never logged.
final class AddMachineCover extends Cover {
  const AddMachineCover([this.input]);

  final String? input;

  @override
  String get name => 'add-machine';

  @override
  List<String> get arguments => [?input];

  @override
  String toString() => name;
}

/// Gives a known machine another address. [input] is one that was found.
final class MoveMachineCover extends Cover {
  const MoveMachineCover(this.machineId, [this.input]);

  final String machineId;
  final String? input;

  @override
  String get name => 'move-machine';

  @override
  List<String> get arguments => [machineId, ?input];

  @override
  String toString() => '$name $machineId';
}

final class SignInAgainCover extends Cover {
  const SignInAgainCover(this.machineId);

  final String machineId;

  @override
  String get name => 'sign-in-again';

  @override
  List<String> get arguments => [machineId];
}

/// A new agent on this phone.
final class NewAgentCover extends Cover {
  const NewAgentCover();

  @override
  String get name => 'new-agent';
}

/// Skills from the internet for an agent of this phone.
final class FindSkillsCover extends Cover {
  const FindSkillsCover(this.agentId);

  final String agentId;

  @override
  String get name => 'find-skills';

  @override
  List<String> get arguments => [agentId];
}

/// Creates a routine, or changes the one with [routineId].
final class RoutineCover extends Cover {
  const RoutineCover({this.machineId, this.routineId});

  final String? machineId;
  final String? routineId;

  @override
  String get name => 'edit-routine';

  @override
  List<String> get arguments => [
    if (machineId case final machine?)
      if (routineId case final routine?) ...[machine, routine],
  ];
}

/// A conversation by voice.
final class TalkCover extends Cover {
  const TalkCover(this.chat);

  final ChatRef chat;

  @override
  String get name => 'talk';

  @override
  List<String> get arguments => [chat.machineId, chat.agentId, chat.chatId];
}
