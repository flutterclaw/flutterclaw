import 'package:fc_design/fc_design.dart';

import '../welcome_step.dart';

/// What the orb above the texts looks like in each step.
extension StepLook on WelcomeStep {
  /// The part of the height that belongs to the orb.
  double get orbShare => switch (this) {
    Waking() => 0.6,
    ChooseHome() => 0.38,
    MovingIn() => 0.46,
    OfferApps() => 0.42,
    CannotStart() => 0.36,
    MeetAgent() || MovedIn() || NowServer() || WriteWhere() => 0.26,
  };

  /// [own] is the color the user has chosen for the agent.
  AgentHue lightWith(AgentHue own) => switch (this) {
    MeetAgent() || NowServer() || WriteWhere() || OfferApps() => own,
    CannotStart() => AgentHue.graphite,
    _ => AgentHue.wing,
  };

  OrbState orbState({required bool isConnecting}) => switch (this) {
    MovingIn() => OrbState.working,
    CannotStart() => OrbState.off,
    _ => isConnecting ? OrbState.working : OrbState.idle,
  };
}
