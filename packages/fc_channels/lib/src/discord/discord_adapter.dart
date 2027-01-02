import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/channel_event.dart';
import '../adapter/service_client.dart';
import '../adapter/thread_history.dart';
import '../shared/seen_places.dart';
import 'discord_api.dart';
import 'discord_changes.dart';
import 'discord_connection.dart';
import 'discord_context.dart';
import 'discord_directory.dart';
import 'discord_events.dart';
import 'discord_files.dart';
import 'discord_history.dart';
import 'discord_identify_budget.dart';
import 'discord_live.dart';
import 'discord_nonces.dart';
import 'discord_replies.dart';
import 'discord_sender.dart';
import 'discord_session.dart';
import 'discord_writes.dart';

final _log = Logger('fc.channels.discord');

/// The connection to one Discord bot.
final class DiscordAdapter
    implements
        ChannelAdapter,
        ChannelReactions,
        ChannelChanges,
        ChecksConnection,
        KnowsChats,
        ReadsThreads {
  factory DiscordAdapter(
    ChannelSetup setup, {
    required String apiUrl,
    required Duration identifySpacing,
    required Duration stepTimeout,
  }) {
    final api = DiscordApi(setup, baseUrl: apiUrl);
    final replies = DiscordReplies(setup.clock);
    final directory = DiscordDirectory(api);
    final writes = DiscordWrites(
      api,
      replies,
      DiscordNonces(setup.clock),
      setup.phrases,
    );
    final events = DiscordEvents(
      directory,
      DiscordFiles(api, setup.http, setup.clock),
    );
    return DiscordAdapter._(
      DiscordContext(
        setup: setup,
        api: api,
        directory: directory,
        events: events,
        history: DiscordHistory(api, directory, events),
        replies: replies,
        budget: DiscordIdentifyBudget(setup.clock),
        stepTimeout: stepTimeout,
      ),
      DiscordSender(writes, setup.phrases),
      DiscordLive(api, writes),
      DiscordChanges(writes, setup.phrases),
      identifySpacing,
    );
  }

  DiscordAdapter._(
    this._context,
    this._sender,
    this._live,
    this._changes,
    this._identifySpacing,
  );

  /// New sessions per day that are left alone for the owner's other uses of
  /// the bot.
  static const _reserve = 10;

  final DiscordContext _context;
  final DiscordSender _sender;
  final DiscordLive _live;
  final DiscordChanges _changes;

  /// Discord allows one identify every five seconds.
  final Duration _identifySpacing;

  DiscordSession _session = DiscordSession();
  Duration? _lastIdentify;
  DiscordConnection? _connection;

  @override
  Future<void> checkConnection() => _connection?.check() ?? Future.value();

  @override
  Future<void> run(ChannelLink link, CancelToken cancel) async {
    if (_context.api.token.isEmpty) {
      throw const ChannelProblem.needsOwner(
        'Enter the bot token in the Discord settings.',
        fault: ChannelFault.incomplete,
      );
    }
    _context.budget.restore(link.recall(discordIdentifyKey));
    try {
      cancel.throwIfCancelled();
      final isResuming = _session.isResumable;
      final Uri url;
      if (isResuming) {
        final known = _session.reachesResumeUrl ? _session.resumeUrl : null;
        url = known ?? (await _gateway(cancel)).url;
      } else {
        url = await _newSessionUrl(cancel);
        _session = DiscordSession();
      }
      final connection = _connection = DiscordConnection(
        _context,
        _session,
        link,
        resume: isResuming,
      );
      try {
        await connection.run(
          url.replace(queryParameters: {'v': '10', 'encoding': 'json'}),
          cancel,
        );
      } finally {
        _connection = null;
        if (!isResuming) _lastIdentify = _context.setup.clock.elapsed();
      }
    } on CancelledException {
      return;
    }
  }

  /// Asks where to connect, after making sure that one more identify is
  /// acceptable.
  Future<Uri> _newSessionUrl(CancelToken cancel) async {
    final wait = _context.budget.wait;
    if (wait > Duration.zero) {
      throw ChannelProblem.passing(
        'Discord sessions keep failing, so the next attempt has to wait',
        retryAfter: wait,
      );
    }
    final (:url, :limit) = await _gateway(cancel);
    final remaining = limit?.integer('remaining');
    if (remaining != null && remaining <= _reserve) {
      throw ChannelProblem.passing(
        'Discord allows hardly any new sessions for this bot today',
        retryAfter: Duration(
          milliseconds: limit?.integer('reset_after') ?? 3600000,
        ),
      );
    }
    final last = _lastIdentify;
    if (last != null) {
      final since = _context.setup.clock.elapsed() - last;
      if (since < _identifySpacing) {
        await cancel.delay(_identifySpacing - since);
      }
    }
    return url;
  }

  /// The address of the gateway and how many sessions may still begin.
  Future<({Uri url, JsonMap? limit})> _gateway(CancelToken cancel) async {
    final ServiceReply reply;
    try {
      reply = await _context.api.call('GET', [
        'gateway',
        'bot',
      ], cancel: cancel);
    } on ServiceUnreachable catch (error) {
      throw ChannelProblem.passing(
        'Discord is unreachable: ${error.reason}',
        fault: ChannelFault.unreachable,
      );
    } on DiscordRateLimited catch (error) {
      throw ChannelProblem.passing(
        '$error',
        fault: ChannelFault.rateLimited,
        retryAfter: error.retryAfter,
      );
    }
    if (reply.status == 401) {
      throw const ChannelProblem.needsOwner(
        discordTokenProblem,
        fault: ChannelFault.tokenRejected,
      );
    }
    final url = Uri.tryParse(reply.json.str('url') ?? '');
    if (!reply.isOk || url == null || !url.hasScheme) {
      throw ChannelProblem.passing(
        'Discord did not say where to connect (HTTP ${reply.status})',
      );
    }
    return (url: url, limit: reply.json.object('session_start_limit'));
  }

  @override
  Future<List<EarlierMessage>> earlierThan(
    MessageReceived message, {
    required CancelToken cancel,
  }) async {
    final botId = (await _whoAmI(cancel)).id;
    return _context.history.earlierThan(message, botId: botId, cancel: cancel);
  }

  @override
  Future<bool> isPrivate(String chatId, {required CancelToken cancel}) async =>
      (await _context.directory.channel(chatId, cancel))?.isPrivate ?? false;

  ChannelAccount? _account;

  Future<ChannelAccount> _whoAmI(CancelToken cancel) async =>
      _session.account ?? (_account ??= await _context.api.account(cancel));

  /// Requests of one visit in the background, which has little time.
  static const _placesToVisit = 5;

  @override
  Future<void> sync(ChannelLink link, CancelToken cancel) async {
    if (_connection != null) return;
    final me = await _whoAmI(cancel);
    link.connected(me);
    final places = SeenPlaces(link, _context.setup.standingOf);
    final missed = await _context.history.missed(
      places,
      most: _placesToVisit,
      now: _context.setup.clock.now(),
      cancel: cancel,
    );
    final read = <(MessageReceived, String?)>[];
    for (final json in missed) {
      try {
        if (await _context.events.message(json, botId: me.id, cancel: cancel)
            case final message?) {
          read.add((message, json.str('guild_id')));
        }
      } on Error catch (error, stack) {
        // It would fail the same way with every visit.
        _log.severe('A message could not be read', error.runtimeType, stack);
      }
    }
    await Future.wait([
      for (final (message, server) in read)
        places.hand(message, server: server),
    ]);
  }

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

  @override
  Future<void> showTyping(
    DeliveryTarget target, {
    required CancelToken cancel,
  }) => _live.showTyping(target, cancel: cancel);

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
