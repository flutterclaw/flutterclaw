import 'package:flutter/widgets.dart';

import '../strings.dart';
import 'seconds.dart';

/// The time since [since], counted while it is on the screen, or a time that is
/// over.
class TimeText extends StatelessWidget {
  const TimeText({
    this.since,
    this.duration,
    this.prefix = '',
    this.style,
    super.key,
  });

  final DateTime? since;
  final Duration? duration;

  /// Stands before the time, like " · ".
  final String prefix;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final words = context.chatStrings;
    Widget text(Duration time) => Text(
      // Below a second it would only flicker.
      time.inSeconds < 1 ? '' : '$prefix${words.elapsed(time)}',
      maxLines: 1,
      softWrap: false,
      style: (style ?? const TextStyle()).copyWith(
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    return switch ((since, duration)) {
      (final since?, null) => SecondsBuilder.since(
        since,
        builder: (context, time) => text(time),
      ),
      (_, final duration?) => text(duration),
      _ => const SizedBox.shrink(),
    };
  }
}
