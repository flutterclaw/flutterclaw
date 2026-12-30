import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart' show ToolCallPart;

import '../pipeline/arguments.dart';

/// A call of one tool, as the conversation has it.
typedef NotedCall = ({String id, String name, JsonMap arguments});

/// The calls in [part]: `tool_call` can hold several.
List<NotedCall> callsIn(ToolCallPart part) {
  final arguments = decodeArguments(part.argumentsJson).arguments ?? const {};
  if (part.name != 'tool_call') {
    return [(id: part.id, name: part.name, arguments: arguments)];
  }
  final calls = switch (arguments['calls']) {
    final List<Object?> list => [for (final item in list) ?asJsonMap(item)],
    final Map<Object?, Object?> one => [?asJsonMap(one)],
    _ => [arguments],
  };
  return [
    for (final (index, call) in calls.indexed)
      (
        id: calls.length == 1 ? part.id : '${part.id}-${index + 1}',
        name: call.str('name') ?? '',
        arguments: switch (call['arguments']) {
          final String text => decodeArguments(text).arguments ?? const {},
          final other => asJsonMap(other) ?? const {},
        },
      ),
  ];
}

/// Every text in [value], which came as JSON.
Iterable<String> textsIn(Object? value) sync* {
  switch (value) {
    case final String text:
      yield text;
    case final List<Object?> list:
      for (final item in list) {
        yield* textsIn(item);
      }
    case final Map<Object?, Object?> map:
      for (final item in map.values) {
        yield* textsIn(item);
      }
  }
}
