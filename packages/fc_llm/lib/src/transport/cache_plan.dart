import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import '../model/request.dart';

/// Where to put cache markers. Providers with explicit caching allow four.
@immutable
final class CachePlan {
  const CachePlan._({
    required this.isActive,
    required this.hour,
    required this.messageMarkers,
  });

  /// Plans the markers of [request].
  ///
  /// Two go to the end of the stable part of the system prompt and to its end;
  /// the others follow the tail of the conversation, where each request reads
  /// what the previous one wrote. A single request writes nothing worth
  /// reading, and writing costs more than not caching.
  factory CachePlan.of(LlmRequest request, {bool allowHour = true}) {
    if (request.pacing == CachePacing.oneShot) return none;
    final system = request.system;
    final blocks = [
      system.stable,
      system.context,
    ].where((text) => text.isNotEmpty).length;
    return CachePlan._(
      isActive: true,
      hour: allowHour && request.pacing == CachePacing.human,
      messageMarkers: blocks == 2 ? 2 : 3,
    );
  }

  static const CachePlan none = CachePlan._(
    isActive: false,
    hour: false,
    messageMarkers: 0,
  );

  final bool isActive;

  /// Keep entries for an hour instead of five minutes. Writing then costs
  /// twice the input price, which only pays when a person types.
  final bool hour;

  /// How many messages at the end carry a marker.
  final int messageMarkers;

  /// The Anthropic form of a marker.
  JsonMap get marker => {'type': 'ephemeral', if (hour) 'ttl': '1h'};

  /// Indexes of the last messages that can carry a marker.
  Set<int> tail(int length, bool Function(int index) canCarry) {
    final marked = <int>{};
    for (var i = length - 1; i >= 0 && marked.length < messageMarkers; i--) {
      if (canCarry(i)) marked.add(i);
    }
    return marked;
  }
}
