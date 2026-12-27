import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/navigation/app_navigator.dart';
import '../../../app/parts/attempt.dart';
import '../../../app/services/app_services.dart';
import '../../../words/words.dart';

/// Addresses of other apps that do nothing before the user agrees in there.
/// Whatever else an agent writes could set something off.
const _harmless = {'mailto', 'tel', 'sms', 'geo', 'maps'};

/// Follows a link in something that the agent [agentId] of [machine] has written.
void followLink(
  BuildContext context,
  WidgetRef ref,
  Uri address, {
  required Machine machine,
  required String agentId,
}) {
  final outside = ref.read(outsideProvider);
  void cannot() => showFcNotice(context, context.words.chatNoApp);
  if (address.isScheme('http') || address.isScheme('https')) {
    unawaited(attempt(context, () => outside.browse(address)));
  } else if (!address.hasScheme) {
    // A file of the agent. Only this phone can show those.
    final path = _decoded(address.path);
    if (machine.kind == MachineKind.phone &&
        path.isNotEmpty &&
        !path.startsWith('/')) {
      context.open(FileSpot(machine.id, agentId, path));
    } else {
      cannot();
    }
  } else if (!_harmless.contains(address.scheme)) {
    cannot();
  } else {
    unawaited(
      attempt(context, () async {
        if (!await outside.open(address) && context.mounted) cannot();
      }),
    );
  }
}

/// Agents write addresses by hand, and a percent sign may only be one.
String _decoded(String path) {
  try {
    return Uri.decodeFull(path);
  } on ArgumentError {
    return path;
  }
}
