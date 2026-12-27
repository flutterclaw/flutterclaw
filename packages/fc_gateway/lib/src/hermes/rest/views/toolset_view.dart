import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// A toolset of an agent: its tools, whether the owner lets the agent use it
/// and whether it can work on this phone.
final class ToolsetState {
  const ToolsetState({
    required this.id,
    required this.description,
    required this.isEnabled,
    required this.isAvailable,
    required this.tools,
  });

  final String id;
  final String description;
  final bool isEnabled;
  final bool isAvailable;
  final List<ToolView> tools;

  /// `files` is shown as `Files`.
  String get label =>
      id.isEmpty ? id : '${id[0].toUpperCase()}${id.substring(1)}';

  List<String> get toolNames =>
      [for (final tool in tools) tool.descriptor.name]..sort();
}

/// The toolsets of [agent], in the order of the runtime. Those a server adds
/// come after them.
List<ToolsetState> toolsetsOf(
  ClawRuntime runtime,
  AgentProfile agent, {
  Principal by = Principal.owner,
}) {
  final tools = <String, List<ToolView>>{};
  for (final tool in runtime.tools.toolsOf(agent.id, by: by)) {
    tools.putIfAbsent(tool.descriptor.toolset, () => []).add(tool);
  }
  final descriptions = {
    for (final set in runtime.tools.toolsets) set.id: set.description,
  };
  return [
    for (final id in {...descriptions.keys, ...tools.keys})
      ToolsetState(
        id: id,
        description: descriptions[id] ?? '',
        isEnabled: !agent.disabledToolsets.contains(id),
        isAvailable: (tools[id] ?? const []).any((tool) => tool.isAvailable),
        tools: tools[id] ?? const [],
      ),
  ];
}

/// A row of `GET /api/tools/toolsets`.
JsonMap toolsetRow(ToolsetState set) => {
  'name': set.id,
  'label': set.label,
  'description': set.description,
  'platform': 'cli',
  'platform_label': 'CLI',
  'enabled': set.isEnabled,
  'available': set.isEnabled && set.isAvailable,
  'configured': set.isAvailable,
  'tools': set.toolNames,
};

/// Turns [name] on or off for [agent]. Null when there is no such toolset.
Future<AgentProfile?> setToolset(
  ClawRuntime runtime,
  AgentProfile agent,
  String name, {
  required bool enabled,
}) async {
  if (!toolsetsOf(runtime, agent).any((set) => set.id == name)) return null;
  if (agent.disabledToolsets.contains(name) != enabled) return agent;
  final disabled = {...agent.disabledToolsets};
  enabled ? disabled.remove(name) : disabled.add(name);
  return runtime.agents.save(agent.copyWith(disabledToolsets: disabled));
}
