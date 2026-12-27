part of 'event.dart';

/// The model is writing the arguments of a call.
final class ToolGeneratingEvent extends HermesEvent {
  const ToolGeneratingEvent(this.name);

  final String name;
}

/// How the server words a tool call for people.
final class ToolLabel {
  const ToolLabel({
    required this.app,
    required this.action,
    required this.text,
    this.preview,
  });

  factory ToolLabel._(JsonMap json) => ToolLabel(
    app: json.str('app') ?? '',
    action: json.str('action') ?? '',
    text: json.str('text') ?? '',
    preview: json.text('preview'),
  );

  final String app;
  final String action;
  final String text;
  final String? preview;

  static List<ToolLabel> _listOf(JsonMap json) => [
    for (final item in json.objects('labels')) ToolLabel._(item),
  ];
}

/// A tool started.
final class ToolStartEvent extends HermesEvent {
  ToolStartEvent._(JsonMap json)
    : callId = json.text('tool_id') ?? json.requireStr('tool_call_id'),
      name = json.str('name') ?? json.requireStr('tool_name'),
      context = json.text('context'),
      arguments = json.object('args') ?? const {},
      argumentsText = json.text('args_text'),
      labels = ToolLabel._listOf(json);

  final String callId;
  final String name;

  /// One line that says what the call does, for example the command.
  final String? context;
  final JsonMap arguments;
  final String? argumentsText;
  final List<ToolLabel> labels;
}

/// A running tool reports progress.
final class ToolProgressEvent extends HermesEvent {
  ToolProgressEvent._(JsonMap json)
    : callId = json.requireStr('tool_id'),
      name = json.str('name') ?? '',
      progress = json.number('progress') ?? 0,
      total = json.number('total'),
      percent = json.integer('percent'),
      message = json.text('message');

  final String callId;
  final String name;
  final double progress;
  final double? total;
  final int? percent;
  final String? message;
}

/// A tool ended.
final class ToolCompleteEvent extends HermesEvent {
  ToolCompleteEvent._(JsonMap json)
    : callId = json.text('tool_id') ?? json.requireStr('tool_call_id'),
      name = json.str('name') ?? json.requireStr('tool_name'),
      context = json.text('context'),
      arguments = json.object('args') ?? const {},
      isError = json.flag('is_error'),
      result = json['result'],
      resultText = json.text('result_text'),
      summary = json.text('summary'),
      duration = json.seconds('duration_s'),
      inlineDiff = json.text('inline_diff'),
      imagePath = json.text('image_path'),
      todos = json['todos'] is List ? json.objects('todos') : null,
      labels = ToolLabel._listOf(json);

  final String callId;
  final String name;
  final String? context;
  final JsonMap arguments;
  final bool isError;

  /// What the tool returned, usually JSON in a string.
  final Object? result;
  final String? resultText;
  final String? summary;
  final Duration? duration;

  /// A diff with ANSI colours.
  final String? inlineDiff;
  final String? imagePath;
  final List<JsonMap>? todos;
  final List<ToolLabel> labels;

  /// [result] as an object, also when it is JSON in a string.
  JsonMap? get resultObject => switch (result) {
    final String text => tryDecodeJsonObject(text),
    final other => asJsonMap(other),
  };
}

/// The output of a tool looks like it tries to instruct the agent.
final class ToolOutputRiskEvent extends HermesEvent {
  ToolOutputRiskEvent._(JsonMap json)
    : callId = json.requireStr('tool_id'),
      name = json.str('name') ?? '',
      risk = json.str('risk') ?? '',
      findings = json.strings('findings'),
      isRedacted = json.flag('redacted');

  final String callId;
  final String name;
  final String risk;
  final List<String> findings;
  final bool isRedacted;
}

/// One entry of the agent's plan.
final class HermesTodo {
  const HermesTodo({
    required this.id,
    required this.content,
    required this.status,
  });

  final String id;
  final String content;

  /// `pending`, `in_progress`, `completed` or `cancelled`.
  final String status;
}

/// The agent's plan changed. Contains the whole plan.
final class TodoUpdatedEvent extends HermesEvent {
  TodoUpdatedEvent._(JsonMap json)
    : revision = json.integer('revision') ?? 0,
      todos = [
        for (final item in json.objects('todos'))
          HermesTodo(
            id: switch (item['id']) {
              final Object id => '$id',
              null => '',
            },
            content: item.str('content') ?? '',
            status: item.str('status') ?? 'pending',
          ),
      ];

  final int revision;
  final List<HermesTodo> todos;
}

/// Output of a background process.
final class TerminalOutputEvent extends HermesEvent {
  const TerminalOutputEvent({required this.processId, required this.chunk});

  final String processId;
  final String chunk;
}

/// A background process ended or its terminal was closed.
final class TerminalCloseEvent extends HermesEvent {
  const TerminalCloseEvent(this.processId);

  final String processId;
}

/// What the agent does in its browser.
final class BrowserProgressEvent extends HermesEvent {
  const BrowserProgressEvent({required this.message, required this.level});

  final String message;
  final String level;
}
