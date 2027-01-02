import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/channel_event.dart';
import '../adapter/service_client.dart';
import '../adapter/thread_history.dart';
import '../shared/seen_places.dart';
import 'slack_api.dart';
import 'slack_changes.dart';
import 'slack_events.dart';
import 'slack_files.dart';
import 'slack_history.dart';
import 'slack_live.dart';
import 'slack_names.dart';
import 'slack_replies.dart';
import 'slack_sender.dart';
import 'slack_socket.dart';
import 'slack_writes.dart';

/// The connection to one Slack app in one workspace.
final class SlackAdapter
    implements
        ChannelAdapter,
        ChannelReactions,
        ChannelChanges,
        ChecksConnection,
        ReadsThreads {
  factory SlackAdapter(ChannelSetup setup, {required String apiUrl}) {
    final api = SlackApi(setup, baseUrl: apiUrl);
    final replies = SlackReplies(setup.clock);
    final writes = SlackWrites(api, setup.http, replies, setup.phrases);
    final events = SlackEvents(
      SlackFiles(api, setup.http, apiUrl: apiUrl),
      SlackNames(api),
      setup.clock,
    );
    return SlackAdapter._(
      SlackContext(
        setup: setup,
        api: api,
        events: events,
        history: SlackHistory(api, events),
        replies: replies,
      ),
      SlackSender(api, setup.http, writes, setup.phrases),
      SlackLive(writes),
      SlackChanges(writes, setup.phrases),
    );
  }

  SlackAdapter._(this._context, this._sender, this._live, this._changes);

  final SlackContext _context;
  final SlackSender _sender;
  final SlackLive _live;
  final SlackChanges _changes;
  SlackIdentity? _identity;
  SlackSocket? _socket;

  @override
  Future<void> checkConnection() => _socket?.check() ?? Future.value();

  @override
  Future<void> run(ChannelLink link, CancelToken cancel) async {
    final api = _context.api;
    if (api.botToken.isEmpty || api.appToken.isEmpty) {
      throw const ChannelProblem.needsOwner(
        'Enter the bot token and the app-level token in the Slack settings.',
        fault: ChannelFault.incomplete,
      );
    }
    try {
      cancel.throwIfCancelled();
      final me = _identity ??= await _whoAmI(cancel);
      final socket = _socket = SlackSocket(_context, link, me);
      await socket.run(cancel);
    } on CancelledException {
      return;
    } finally {
      _socket = null;
    }
  }

  Future<SlackIdentity> _whoAmI(CancelToken cancel) async {
    try {
      final reply = await _context.api.call('auth.test', cancel: cancel);
      final body = reply.json;
      final userId = body.str('user_id');
      if (userId == null) {
        throw const ChannelProblem.passing('Slack did not say who the bot is');
      }
      return (
        userId: userId,
        botId: body.str('bot_id'),
        name: '@${body.str('user') ?? userId}',
      );
    } on SlackError catch (error) {
      throw error.toProblem();
    } on ServiceUnreachable catch (error) {
      throw ChannelProblem.passing(
        'Slack is unreachable: ${error.reason}',
        fault: ChannelFault.unreachable,
      );
    }
  }

  /// Requests of one visit in the background, which has little time.
  static const _placesToVisit = 5;

  @override
  Future<void> sync(ChannelLink link, CancelToken cancel) async {
    if (_socket != null) return;
    final me = _identity ??= await _whoAmI(cancel);
    link.connected(ChannelAccount(id: me.userId, name: me.name));
    final places = SeenPlaces(
      link,
      _context.setup.standingOf,
      answersInThreads: true,
    );
    final events = await _context.history.missed(
      places,
      me: me,
      commands: () => link.allCommands,
      most: _placesToVisit,
      now: _context.setup.clock.now(),
      cancel: cancel,
    );
    await Future.wait([for (final event in events) places.hand(event)]);
  }

  @override
  Future<List<EarlierMessage>> earlierThan(
    MessageReceived message, {
    required CancelToken cancel,
  }) async => _context.history.earlierThan(
    message,
    me: _identity ??= await _whoAmI(cancel),
    cancel: cancel,
  );

  @override
  Future<SendOutcome> send(
    OutgoingMessage message, {
    String? preview,
    required CancelToken cancel,
  }) => _sender.send(message, preview: preview, cancel: cancel);

  @override
  Future<SendOutcome> change(
    OutgoingMessage message, {
    required CancelToken cancel,
  }) => _changes.change(message, cancel: cancel);

  @override
  Future<String?> showPreview(
    DeliveryTarget target,
    String text, {
    String? current,
    required CancelToken cancel,
  }) => _live.showPreview(target, text, current: current, cancel: cancel);

  @override
  Future<void> dropPreview(
    DeliveryTarget target,
    String preview, {
    required CancelToken cancel,
  }) => _live.dropPreview(target, preview, cancel: cancel);

  /// Slack has no typing sign for bots.
  @override
  Future<void> showTyping(
    DeliveryTarget target, {
    required CancelToken cancel,
  }) async {}

  @override
  Future<void> markSeen(
    DeliveryTarget target,
    String messageId, {
    required CancelToken cancel,
  }) => _live.markSeen(target, messageId, cancel: cancel);

  @override
  Future<String> ask(
    DeliveryTarget target,
    String text,
    List<ChannelButton> buttons, {
    required CancelToken cancel,
  }) => _live.ask(target, text, buttons, cancel: cancel);

  @override
  Future<void> closeQuestion(
    DeliveryTarget target,
    String messageId,
    String text, {
    required CancelToken cancel,
  }) => _live.closeQuestion(target, messageId, text, cancel: cancel);
}
