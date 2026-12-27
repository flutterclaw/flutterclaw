import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// The one place commands can run on a phone: its Linux sandbox, when the
/// system allows one.
JsonMap terminalBackends(HostServices host) {
  final isReady = host.shell != null;
  return {
    'active': 'local',
    'backends': [
      {
        'name': 'local',
        'label': 'Linux sandbox',
        'description': 'Commands run in a sandbox on the phone.',
        'active': true,
        'status': isReady ? 'ready' : 'unavailable',
        'detail': isReady ? '' : 'This phone has no Linux sandbox.',
      },
    ],
  };
}
