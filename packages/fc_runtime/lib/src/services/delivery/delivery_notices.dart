import '../../api/channel.dart';
import '../../api/cron.dart';
import '../../api/host.dart';
import '../../kernel/kernel.dart';
import '../cron/cron_notices.dart';

/// Tells the user about messages that somebody has to decide about.
///
/// Those of a routine have one notification together that names it, and a new
/// one takes its place: there can be one each day until somebody sees to it.
final class DeliveryNotices {
  const DeliveryNotices(this._kernel);

  final Kernel _kernel;

  void show(
    Delivery delivery,
    DeliveryStatus status,
    String reason, {
    required String agentId,
  }) {
    final job = _jobOf(delivery);
    final what = job != null && delivery.admissionId != null
        ? status == DeliveryStatus.unknown
              ? _kernel.say('The result may not have arrived')
              : _kernel.say('The result was not sent')
        : switch (status) {
            _ when delivery.message.change != null => _kernel.say(
              'A message may still be there unchanged',
            ),
            DeliveryStatus.unknown => _kernel.say(
              'A message may not have arrived',
            ),
            _ => _kernel.say('A message was not sent'),
          };
    final why = _kernel.say('{name}: {text}', {
      'name': _nameOf(delivery.message.target.channel),
      'text': reason,
    });
    _kernel.host.notifier.show(
      HostNotice(
        kind: NoticeKind.failure,
        id: _idOf(delivery, job),
        agentId: agentId,
        sessionId: delivery.sessionId,
        title: job?.name ?? what,
        body: job == null ? why : '$what\n$why',
      ),
    );
  }

  void dismiss(Delivery delivery) =>
      _kernel.host.notifier.dismiss(_idOf(delivery, _jobOf(delivery)));

  /// The routine reaches its chat again, so what was said about it is over.
  void arrived(Delivery delivery) {
    if (_jobOf(delivery) case final job?) {
      _kernel.host.notifier.dismiss(_idOf(delivery, job));
    }
  }

  CronJob? _jobOf(Delivery delivery) {
    final cron = _kernel.store.cron;
    final jobId = switch (delivery.sessionId) {
      final id? => cron.jobOf(id),
      null => null,
    };
    return jobId == null ? null : cron.find(jobId);
  }

  String _nameOf(String channel) =>
      _kernel.channels?.channels
          .where((view) => view.id == channel)
          .firstOrNull
          ?.name ??
      channel;

  /// The one about a result opens the page of its routine, where it can be sent
  /// again, and the others the chat they come from.
  static String _idOf(Delivery delivery, CronJob? job) => switch (job) {
    null => 'delivery-${delivery.id}',
    CronJob(:final id) when delivery.admissionId == null =>
      'delivery-${cronNoticeId(id)}',
    CronJob(:final id) => cronUnsentNoticeId(id),
  };
}
