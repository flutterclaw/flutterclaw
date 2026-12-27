import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../api/path_scrubber.dart';

/// Largest image or recording that is sent along with a result.
const int maxMediaBytes = 8 * 1024 * 1024;

/// The tools of the phone that [by] may use through [agentId] right now: those
/// the platform supplies. Everything else an agent can do, such as running
/// commands or reading its files, is not offered here.
List<ToolDescriptor> phoneTools(
  ClawRuntime runtime,
  String agentId,
  Principal by,
) {
  final ofPhone = {
    for (final tool in runtime.host.tools.tools) tool.descriptor.name,
  };
  return [
    for (final view in runtime.tools.toolsOf(agentId, by: by))
      if (view.isEnabled &&
          view.isAvailable &&
          ofPhone.contains(view.descriptor.name))
        view.descriptor,
  ]..sort((a, b) => a.name.compareTo(b.name));
}

/// A tool as `tools/list` shows it.
JsonMap mcpTool(ToolDescriptor tool) {
  final readsOnly =
      tool.risk == ToolRisk.read || tool.risk == ToolRisk.readPrivate;
  return {
    'name': tool.name,
    'description': tool.description,
    'inputSchema': tool.parameters,
    'annotations': {
      'readOnlyHint': readsOnly,
      'destructiveHint': tool.risk == ToolRisk.control,
      'openWorldHint':
          tool.risk == ToolRisk.outbound || tool.risk == ToolRisk.spend,
    },
  };
}

/// What a tool returned as the result of `tools/call`.
Future<JsonMap> mcpResult(ClawRuntime runtime, ToolResult result) async {
  final text = PathScrubber(runtime).text(result.text);
  final content = <JsonMap>[
    if (text.isNotEmpty) {'type': 'text', 'text': text},
  ];
  for (final media in result.media) {
    final kind = media.isImage
        ? 'image'
        : media.isAudio
        ? 'audio'
        : null;
    final bytes = kind == null ? null : await _read(runtime, media);
    content.add(
      bytes == null
          ? {
              'type': 'text',
              'text': 'A ${media.mimeType} file that cannot be sent here.',
            }
          : {
              'type': kind,
              'data': base64.encode(bytes),
              'mimeType': media.mimeType,
            },
    );
  }
  return {'content': content, 'isError': result.isError};
}

/// The bytes of [media], or null when it is too large or gone.
Future<List<int>?> _read(ClawRuntime runtime, MediaPart media) async {
  final bytes = <int>[];
  try {
    await for (final chunk in runtime.media.open(media.blob)) {
      bytes.addAll(chunk);
      if (bytes.length > maxMediaBytes) return null;
    }
  } on Exception {
    return null;
  }
  return bytes;
}
