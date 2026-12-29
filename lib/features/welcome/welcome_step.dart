import '../../local/this_phone.dart';

/// Where the first start stands.
sealed class WelcomeStep {
  const WelcomeStep();
}

/// This phone is about to answer.
final class Waking extends WelcomeStep {
  const Waking();
}

/// Nothing is set up. The main way is this phone.
final class ChooseHome extends WelcomeStep {
  const ChooseHome();
}

/// An account is there. Who is the agent?
final class MeetAgent extends WelcomeStep {
  const MeetAgent();
}

/// The agent is there. What does the phone need to be its server?
final class NowServer extends WelcomeStep {
  const NowServer();
}

/// "Where do you want to write to it?"
final class WriteWhere extends WelcomeStep {
  const WriteWhere();
}

/// The agent is there, and could use the other apps of the phone.
final class OfferApps extends WelcomeStep {
  const OfferApps(this.agent);

  /// Its name.
  final String agent;
}

final class MovingIn extends WelcomeStep {
  const MovingIn(this.done);

  /// From 0 to 1.
  final double done;
}

final class MovedIn extends WelcomeStep {
  const MovedIn(this.report);

  final MigrationReport report;
}

final class CannotStart extends WelcomeStep {
  const CannotStart(this.reason);

  final PhoneBroken reason;
}

/// Decides from what is there, so that somebody who comes back in the middle
/// goes on at the right place without anything having been saved about it.
///
/// [wantsPhone] is what the user has said since this page was opened, or null.
/// [after] is where they have got to since their agent is there.
WelcomeStep stepOf({
  required PhoneState phone,
  required bool hasAccount,
  required bool isWelcomed,
  required bool? wantsPhone,
  WelcomeStep? after,
}) => switch (phone) {
  PhoneMovingIn(:final done) => MovingIn(done),
  PhoneBroken() => CannotStart(phone),
  // Somebody who has been here before knows what they want, and does not wait.
  PhoneStarting() => isWelcomed ? const ChooseHome() : const Waking(),
  PhoneReady() when after != null => after,
  PhoneReady(:final movedIn?) when !isWelcomed => MovedIn(movedIn.whole),
  PhoneReady() when hasAccount && (wantsPhone ?? !isWelcomed) =>
    const MeetAgent(),
  PhoneReady() => const ChooseHome(),
};

/// The agent the phone made for itself, which nobody has changed yet. Null when
/// there is none, or when the user has already made one their own.
///
/// One from version 1 or from a backup can have the same [AgentProfile.revision]
/// but has a name of its own.
AgentProfile? blankAgent(List<AgentProfile> agents) => switch (agents) {
  [final agent]
      when agent.revision <= 1 &&
          agent.name == blankName &&
          agent.emoji.isEmpty &&
          agent.description.isEmpty =>
    agent,
  _ => null,
};

/// What the phone calls the agent it makes for itself.
const String blankName = 'FlutterClaw';
