import 'package:fc_core/fc_core.dart';

import '../model/content.dart';
import '../provider/profile.dart';
import 'route_call.dart';

/// Servers that refuse a request with a field that they do not know, and know
/// none for thoughts.
const List<String> _strict = [
  'cerebras.ai',
  'sambanova.ai',
  'hunyuan.cloud.tencent.com',
];

/// Servers that refuse an answer with tool calls whose thoughts are missing.
const List<String> _insisting = [
  'moonshot.ai',
  'moonshot.cn',
  'api.kimi.com',
  'api.deepseek.com',
  'xiaomimimo.com',
];

/// Models that do the same wherever they run. Kimi is none of them: who only
/// sells it takes it without.
final RegExp _insistingModel = RegExp(r'deepseek|(?:^|[/_-])mimo(?:$|[._:-])');

/// Beam refuses every answer without thoughts, also in a chat without tools.
final RegExp _beam = RegExp(r'(?:^|[/_-])beam(?:$|[._:-])');

bool _isOf(String host, List<String> known) =>
    known.any((it) => host == it || host.endsWith('.$it'));

/// Where a chat-completions server reads the thoughts of earlier answers.
ReasoningReplay replayStyleOf(RouteCall call) {
  final style = call.profile.replay;
  final host = call.provider.baseUrl.host.toLowerCase();
  if (call.leaveThoughtsOut || _isOf(host, _strict)) {
    return ReasoningReplay.none;
  }
  return style == ReasoningReplay.content && call.provider.isLocal
      ? ReasoningReplay.anyName
      : style;
}

/// The thoughts of answer [index] for the message it is sent back as. They only
/// go to the server and the model they came from.
///
/// Where an answer without thoughts is refused, one that has none gets a space:
/// that of another model, or one whose thoughts were dropped. An empty text is
/// refused like a missing one.
JsonMap thoughtsToSend(
  RouteCall call,
  int index,
  String format, {
  required bool usesTools,
}) {
  final style = replayStyleOf(call);
  if (style == ReasoningReplay.none) return const {};
  final state = call.replayOf(index, format);
  final kept = state == null ? null : _stateOf(state);
  if (style == ReasoningReplay.details) {
    if (kept != null) return kept;
  } else if (_textOf(kept) case final text when text.isNotEmpty) {
    return {
      if (style != ReasoningReplay.reasoning) 'reasoning_content': text,
      if (style != ReasoningReplay.content) 'reasoning': text,
    };
  }
  final model = call.modelId.toLowerCase();
  final host = call.provider.baseUrl.host.toLowerCase();
  final isNeeded =
      _beam.hasMatch(model) ||
      usesTools && (_insistingModel.hasMatch(model) || _isOf(host, _insisting));
  return isNeeded ? const {'reasoning_content': ' '} : const {};
}

JsonMap? _stateOf(ReplayState state) => state.items
    .map((item) => item.object('state'))
    .nonNulls
    .where((json) => json.isNotEmpty)
    .firstOrNull;

/// The thoughts in [state] as text, which are paid for again with every request
/// that they go back with. Empty where a provider keeps them unreadable.
String thoughtsIn(ReplayState state) => _textOf(_stateOf(state));

String _textOf(JsonMap? state) =>
    state?.str('reasoning_content') ??
    state?.str('reasoning') ??
    [
      for (final detail
          in state?.objects('reasoning_details') ?? const <JsonMap>[])
        detail.str('text') ?? detail.str('summary') ?? '',
    ].join();
