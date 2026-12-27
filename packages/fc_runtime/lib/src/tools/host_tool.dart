import 'package:fc_core/fc_core.dart';

import '../api/host.dart';
import '../api/principal.dart';
import '../api/tool.dart';
import 'text_window.dart';
import 'tool_traits.dart';

/// A tool the platform side runs, such as the camera or the calendar.
final class HostToolAdapter extends Tool implements ExplainsAbsence {
  HostToolAdapter(this.tool, this._provider);

  final HostTool tool;
  final HostToolProvider _provider;

  @override
  ToolDescriptor get descriptor => tool.descriptor;

  @override
  bool isAvailable(Principal principal) => tool.isAvailable;

  @override
  String? get absenceReason => tool.isAvailable ? null : tool.unavailableReason;

  @override
  ToolActionSummary describe(JsonMap arguments) {
    // An "always" for one action of a tool must not cover its others: reading
    // a calendar is not deleting from it.
    final action = arguments.str('action');
    final what = action == null ? name : '$name: $action';
    return ToolActionSummary(
      action: [
        what,
        for (final MapEntry(:key, :value) in arguments.entries)
          if (key != 'action' && value != null)
            '$key: ${middleCut(value is String ? value : canonicalJson(value), 2000)}',
      ].join('\n'),
      explanation: safeHead(descriptor.description.split('\n').first, 200),
      scope: what,
      scopeLabel: what,
    );
  }

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) => _provider
      .run(HostToolCall(name: name, arguments: arguments, context: context));
}
