import 'package:fc_openclaw/fc_openclaw.dart';

import '../../api/files.dart';
import '../../api/timeline.dart';
import 'gateway_files.dart';
import 'live_run.dart';

/// The longest output of a tool that is kept for looking at it.
const maxToolOutput = 8000;

/// One use of a tool, from the call in the transcript, what was watched while
/// it ran, and its result.
ToolStep toolStep({
  required String callId,
  required String name,
  required Map<String, Object?> arguments,
  required bool isParallel,
  required GatewayMedia media,
  required String sessionKey,
  ChatMessage? result,
  ToolState? live,
  LiveRun? run,
  DateTime? startedAt,
}) {
  final hasFinished = run?.finished.contains(callId) ?? false;
  final state = switch ((result, live)) {
    (final ChatMessage result, _) =>
      result.isError ? StepState.failed : StepState.done,
    (_, final ToolState live) when hasFinished =>
      live.isError ? StepState.failed : StepState.done,
    _ when run?.isActive ?? false => StepState.running,
    _ => StepState.skipped,
  };
  final raw = result?.text ?? (hasFinished ? live?.output : null);
  final text = raw?.trimRight();
  final isCut = text != null && text.length > maxToolOutput;
  return ToolStep(
    id: 't:$callId',
    tool: name,
    arguments: arguments,
    target: _target(arguments),
    state: state,
    startedAt: startedAt,
    summary: _summary(text),
    output: text == null || text.isEmpty
        ? null
        : isCut
        ? text.substring(0, maxToolOutput)
        : text,
    isOutputCut: isCut,
    files: _files(result, callId, media, sessionKey),
    isParallel: isParallel,
  );
}

String? _target(Map<String, Object?> arguments) {
  for (final key in const [
    'command',
    'path',
    'file_path',
    'url',
    'query',
    'pattern',
  ]) {
    if (arguments[key] case final String value when value.isNotEmpty) {
      return value.length > 200 ? '${value.substring(0, 199)}…' : value;
    }
  }
  return null;
}

String? _summary(String? output) {
  if (output == null) return null;
  var start = 0;
  while (start < output.length) {
    var end = output.indexOf('\n', start);
    if (end < 0) end = output.length;
    final line = output.substring(start, end).trim();
    if (line.isNotEmpty) {
      return line.length > 120 ? '${line.substring(0, 119)}…' : line;
    }
    start = end + 1;
  }
  return null;
}

List<ChatFile> _files(
  ChatMessage? result,
  String callId,
  GatewayMedia media,
  String sessionKey,
) {
  if (result == null) return const [];
  return [
    for (final (index, part) in result.parts.whereType<ImagePart>().indexed)
      ?media.image(part, sessionKey: sessionKey, fallbackId: '$callId:$index'),
    for (final part in result.parts.whereType<FilePart>())
      ?media.media(part.media, sessionKey: sessionKey),
    for (final entry in result.media)
      ?media.media(entry, sessionKey: sessionKey),
  ];
}
