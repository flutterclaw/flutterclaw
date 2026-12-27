import 'package:fc_core/fc_core.dart';

import '../model/media_work.dart';
import '../model/usage.dart';

/// The tokens in an answer about media. Providers name them in two ways.
LlmUsage mediaUsage(JsonMap json) {
  final usage =
      json.object('usage') ?? json.object('usageMetadata') ?? const {};
  int read(List<String> names) =>
      names.map(usage.integer).nonNulls.firstOrNull ?? 0;
  return LlmUsage(
    input: read(const ['input_tokens', 'prompt_tokens', 'promptTokenCount']),
    output:
        read(const [
          'output_tokens',
          'completion_tokens',
          'candidatesTokenCount',
        ]) +
        read(const ['thoughtsTokenCount']),
    calls: 1,
  );
}

/// Dollars for writing down a recording: what the provider says, or its length.
double? transcriptionCost(MediaModel model, JsonMap json, LlmUsage usage) {
  final stated = _stated(json);
  if (stated != null) return stated;
  final seconds =
      json.object('usage')?.number('seconds') ??
      json.object('usage')?.number('prompt_audio_seconds') ??
      json.number('duration');
  final perSecond = model.perSecond;
  return seconds != null && perSecond != null
      ? seconds * perSecond
      : _byTokens(model, usage);
}

/// Dollars for making [count] pictures.
double? imageCost(MediaModel model, JsonMap json, LlmUsage usage, int count) =>
    _stated(json) ??
    switch (model.perImage) {
      final each? => each * count,
      null => _byTokens(model, usage),
    };

/// xAI counts in ten-billionths of a dollar.
double? _stated(JsonMap json) {
  final usage = json.object('usage');
  final ticks = usage?.number('cost_in_usd_ticks');
  return ticks == null ? usage?.number('cost') : ticks / 1e10;
}

double? _byTokens(MediaModel model, LlmUsage usage) {
  final price = model.price;
  if (price == null || usage.total == 0) return null;
  return (usage.input * price.input + usage.output * price.output) / 1000000;
}
