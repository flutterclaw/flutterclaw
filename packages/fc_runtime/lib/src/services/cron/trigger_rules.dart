import '../../api/cron.dart';
import '../../kernel/refuse.dart';
import '../../tools/net/address_guard.dart';
import '../../tools/net/host_kind.dart';

/// Refuses a trigger that is malformed or would cost too much.
void checkTrigger(CronTrigger trigger) {
  if (trigger case LooksAgain(:final every, :final text)) {
    if (every < CronTrigger.fastestPace) {
      throw invalid(
        'schedule',
        'The phone looks at most every '
            '${CronTrigger.fastestPace.inMinutes} minutes.',
      );
    }
    if (every > const Duration(days: 366)) {
      throw invalid('schedule', 'The longest interval is one year.');
    }
    _checkText(text);
  }
  switch (trigger) {
    case PageChanged(:final url, :final isHome):
      final refusal = isHome
          ? refusalOfUrl(url, isTrusted: true)
          : isAtHome(url)
          ? 'This address is on this phone or in the network of the user. A '
                'routine opens it when the user agrees to exactly this '
                'address: set "home" to true.'
          : refusalOfUrl(url);
      if (refusal != null) throw invalid('schedule', refusal);
      if ('$url'.length > 2000) {
        throw invalid('schedule', 'The address is too long.');
      }
    case MessageCame(:final text):
      _checkText(text);
    case MailCame(:final account, :final from):
      _checkText(account);
      _checkText(from);
    case PlaceCrossed(
      :final name,
      :final latitude,
      :final longitude,
      :final radius,
    ):
      if (!(latitude.abs() <= 90 && longitude.abs() <= 180)) {
        throw invalid('schedule', 'There is no such place on earth.');
      }
      if (!(radius >= CronTrigger.smallestRadius &&
          radius <= CronTrigger.largestRadius)) {
        throw invalid(
          'schedule',
          'The radius must be between ${CronTrigger.smallestRadius.round()} m '
              'and ${CronTrigger.largestRadius ~/ 1000} km.',
        );
      }
      if (name.length > 100) {
        throw invalid('schedule', 'The name of the place is too long.');
      }
    case FileChanged() || WebhookCame() || ChargerConnected() || RoutineEnded():
  }
}

void _checkText(String? text) {
  if (text != null && text.length > 200) {
    throw invalid('schedule', 'The text to look for is too long.');
  }
}
