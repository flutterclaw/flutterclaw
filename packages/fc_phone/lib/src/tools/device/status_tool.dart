import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/ability.dart';
import '../../phone/phone.dart';
import '../phone_tool.dart';
import '../support/card.dart';
import '../support/output.dart';
import '../support/schema.dart';

/// Battery, network, storage: nothing personal.
final class PhoneStatusTool extends PhoneTool {
  const PhoneStatusTool();

  @override
  HostTool? offer(Phone phone) {
    if (!phone.abilities.contains(PhoneAbility.status)) return null;
    return HostTool(
      descriptor: ToolDescriptor(
        name: 'phone_status',
        toolset: 'phone',
        isParallelSafe: true,
        description:
            'Battery, network, free storage and memory, model, system, '
            'language and local time of this phone.',
        parameters: schema({}),
      ),
    );
  }

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final phone = request.phone;
    final facts = phone.facts;
    final state = await request.wait(phone.readings());
    final now = request.clock.now();
    final battery = state.battery;
    return answer({
      'name': facts.name,
      'model': facts.model,
      'system': '${facts.system} ${facts.systemVersion}',
      'app_version': '${facts.appVersion} (${facts.appBuild})',
      'language': facts.language,
      'local_time': request.zone.text(now),
      'app_on_screen': phone.isOnScreen,
      if (battery != null) 'battery_percent': (battery * 100).round(),
      'charging': state.isCharging,
      if (state.isFull) 'battery_full': true,
      if (state.isPowerSaving) 'power_saving': true,
      'network': state.network.name,
      if (state.isMetered) 'metered': true,
      if (state.heat != Heat.normal) 'heat': state.heat.name,
      'storage': _space(state.storageFree, state.storageTotal),
      'memory': _space(state.memoryFree, state.memoryTotal),
      if (state.isMemoryLow) 'memory_low': true,
      if (state.upSince case final up?) 'up_since': request.zone.text(up),
    });
  }

  static String? _space(int? free, int? total) {
    String size(int bytes) => bytes >= 1 << 30
        ? '${(bytes / (1 << 30)).toStringAsFixed(1)} GB'
        : '${(bytes / (1 << 20)).round()} MB';
    return switch ((free, total)) {
      (final free?, final total?) => '${size(free)} free of ${size(total)}',
      (final free?, null) => '${size(free)} free',
      _ => null,
    };
  }

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async {
    final say = request.say;
    return card(
      say,
      say('Check this phone'),
      explanation: say('It sees battery, network, storage, model and system.'),
      always: (scope: 'read', label: say('checking this phone')),
    );
  }
}
