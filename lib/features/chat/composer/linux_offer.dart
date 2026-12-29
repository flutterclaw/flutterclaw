import 'package:fc_client/fc_client.dart' show Machine, MachineKind;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/navigation/app_navigator.dart';
import '../../../app/services/app_services.dart';
import '../../../app/services/linux_home.dart';
import '../../../words/words.dart';

final RegExp _shell = RegExp(r'^/sh(\s|$)', caseSensitive: false);

/// Offers to set up Linux when [line] is a command for it and there is none.
/// True when there is nothing to run yet.
Future<bool> offersLinux(
  BuildContext context,
  WidgetRef ref,
  Machine machine,
  String line,
) async {
  if (machine.kind != MachineKind.phone || !_shell.hasMatch(line)) return false;
  final isThere = switch (ref.read(linuxProvider).state.value) {
    // The agent says why.
    LinuxReady() || LinuxUnsupported() => true,
    LinuxMissing() || LinuxInstalling() || LinuxBroken() => false,
  };
  if (isThere) return false;
  final words = context.words;
  final wantsIt = await showFcConfirm(
    context,
    title: words.chatLinuxTitle,
    message: words.chatLinuxText,
    confirm: words.chatLinuxSetUp,
  );
  if (wantsIt && context.mounted) context.open(const LinuxSpot());
  return true;
}
