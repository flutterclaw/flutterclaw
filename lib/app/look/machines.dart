import 'package:fc_client/fc_client.dart' show Machine, MachineKind;
import 'package:fc_design/fc_design.dart' show FcIcon;
import 'package:flutter/widgets.dart';

import '../../words/words.dart';
import '../state/live_watch.dart';

/// How machines look, wherever they are mentioned.
extension MachineLook on MachineKind {
  FcIcon get icon => switch (this) {
    MachineKind.phone => FcIcon.phone,
    MachineKind.hermes || MachineKind.openClaw => FcIcon.computer,
  };

  /// Of the program, for people who know it. Null for this phone.
  String? get programName => switch (this) {
    MachineKind.phone => null,
    MachineKind.hermes => 'Hermes',
    MachineKind.openClaw => 'OpenClaw',
  };
}

extension MachineName on Machine {
  /// "This phone", or the name the user gave it. Follows changes; only for use
  /// while building.
  String nameIn(BuildContext context) => kind == MachineKind.phone
      ? context.words.appThisPhone
      : info.watch(context).name;

  /// The same inside a sentence: "on this phone".
  String nameWithin(BuildContext context) => kind == MachineKind.phone
      ? context.words.appThisPhoneWithin
      : info.watch(context).name;

  /// [nameIn] for use outside of building.
  String nameFor(Words words) =>
      kind == MachineKind.phone ? words.appThisPhone : info.value.name;
}
