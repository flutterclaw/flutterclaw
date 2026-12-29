import '../../api/channel.dart';
import '../../api/host.dart';
import '../../kernel/kernel.dart';

/// Tells the user about messages that somebody has to decide about.
final class DeliveryNotices {
  const DeliveryNotices(this._kernel);

  final Kernel _kernel;

  void show(
    Delivery delivery,
    DeliveryStatus status,
    String reason, {
    required String agentId,
  }) => _kernel.host.notifier.show(
    HostNotice(
      kind: NoticeKind.failure,
      id: _idOf(delivery.id),
      agentId: agentId,
      sessionId: delivery.sessionId,
      title: switch (status) {
        _ when delivery.message.change != null => _kernel.say(
          'A message may still be there unchanged',
        ),
        DeliveryStatus.unknown => _kernel.say('A message may not have arrived'),
        _ => _kernel.say('A message was not sent'),
      },
      body: _kernel.say('{name}: {text}', {
        'name': _nameOf(delivery.message.target.channel),
        'text': reason,
      }),
    ),
  );

  void dismiss(String deliveryId) =>
      _kernel.host.notifier.dismiss(_idOf(deliveryId));

  String _nameOf(String channel) =>
      _kernel.channels?.channels
          .where((view) => view.id == channel)
          .firstOrNull
          ?.name ??
      channel;

  static String _idOf(String id) => 'delivery-$id';
}
