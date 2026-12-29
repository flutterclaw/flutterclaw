import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../api/tool.dart';

/// A tool made of a function.
final class FakeTool extends Tool {
  FakeTool(
    String name, {
    ToolRisk risk = ToolRisk.read,
    bool isEager = true,
    bool isParallelSafe = false,
    bool hasUntrustedOutput = false,
    String toolset = 'files',
    JsonMap parameters = const {'type': 'object', 'properties': {}},
    Duration timeout = const Duration(minutes: 2),
    bool needsForeground = false,
    bool waitsForUser = false,
    this.scope,
    Future<ToolResult> Function(JsonMap arguments, ToolContext context)?
    handler,
  }) : handler = handler ?? ((_, _) async => const ToolResult(text: 'done')),
       descriptor = ToolDescriptor(
         name: name,
         description: 'Test tool $name.',
         parameters: parameters,
         toolset: toolset,
         risk: risk,
         isEager: isEager,
         isParallelSafe: isParallelSafe,
         hasUntrustedOutput: hasUntrustedOutput,
         timeout: timeout,
         needsForeground: needsForeground,
         waitsForUser: waitsForUser,
       );

  @override
  final ToolDescriptor descriptor;
  final Future<ToolResult> Function(JsonMap arguments, ToolContext context)
  handler;
  final String? scope;

  /// Arguments of the calls that ran.
  final List<JsonMap> calls = [];

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) =>
      ToolActionSummary(
        action: '$name ${jsonEncode(arguments)}',
        explanation: 'Runs a test tool.',
        scope: scope,
        scopeLabel: scope,
      );

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) {
    calls.add(arguments);
    return handler(arguments, context);
  }
}
