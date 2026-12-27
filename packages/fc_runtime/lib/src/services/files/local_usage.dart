import '../../api/catalog.dart';
import '../../api/runtime.dart';
import '../../kernel/kernel.dart';
import '../../kernel/zones.dart';

/// Token counts per day, where a day is one in the time zone of the phone.
final class LocalUsage implements UsageService {
  const LocalUsage(this._kernel);

  final Kernel _kernel;

  @override
  List<UsageRow> daily({required DateTime since, String? agentId}) =>
      _kernel.store.usage.daily(
        sinceDay: localDay(since, _kernel.host.status.timeZone),
        agentId: agentId,
      );
}
