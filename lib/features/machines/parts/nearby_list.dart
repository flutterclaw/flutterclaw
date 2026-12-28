import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/services/app_services.dart';
import '../../../app/services/nearby_machines.dart';
import '../../../app/state/live_watch.dart';
import '../../../words/words.dart';

/// Machines that announce themselves in the network and that this app does not
/// know. Takes no room while there are none. Looks around only while it is on
/// the screen.
class NearbyList extends ConsumerStatefulWidget {
  const NearbyList({required this.onUse, super.key});

  /// Gets the address of the one that was chosen.
  final ValueChanged<String> onUse;

  @override
  ConsumerState<NearbyList> createState() => _NearbyListState();
}

class _NearbyListState extends ConsumerState<NearbyList> {
  late final NearbyMachines _nearby = ref.read(nearbyProvider);
  late final AppLifecycleListener _life;
  VoidCallback? _stop;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(onShow: _look, onHide: _rest);
    _look();
  }

  void _look() => _stop ??= _nearby.look();

  void _rest() {
    _stop?.call();
    _stop = null;
  }

  @override
  void dispose() {
    _life.dispose();
    _rest();
    super.dispose();
  }

  static String? _placeOf(String? address) {
    final uri = address == null ? null : Uri.tryParse(address);
    return uri == null ? null : '${uri.host.toLowerCase()}:${uri.port}';
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final known = {
      for (final machine in ref.watch(fleetProvider).machines.watch(context))
        _placeOf(machine.info.value.address),
    };
    final others = [
      for (final machine in _nearby.found.watch(context))
        if (!known.contains(_placeOf(machine.address))) machine,
    ];
    if (others.isEmpty) return const SizedBox(width: double.infinity);
    return FcSection(
      header: words.machinesNearby,
      children: [
        for (final machine in others)
          FcRow(
            icon: FcIcon.computer,
            title: words.revealed(machine.name),
            subtitle: words.revealed(machine.address),
            onTap: () => widget.onUse(machine.address),
          ),
      ],
    );
  }
}
