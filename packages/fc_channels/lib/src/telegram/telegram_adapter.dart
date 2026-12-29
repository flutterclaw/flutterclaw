import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/service_client.dart';
import 'telegram_api.dart';
import 'telegram_changes.dart';
import 'telegram_live.dart';
import 'telegram_outbound.dart';
import 'telegram_receiver.dart';
import 'telegram_updates.dart';

final _log = Logger('fc.channels.telegram');

const _longPoll = Duration(seconds: 50);

/// Conflicts in a row that are taken for a passing one, as when the owner tries
/// the token elsewhere. Only a person can end more of them.
const _maxConflicts = 2;

/// The connection to one Telegram bot.
final class TelegramAdapter
    implements
        ChannelAdapter,
        ChannelReactions,
        ChannelChanges,
        ChecksConnection {
  TelegramAdapter({
    required this._api,
    required this._outbound,
    required this._live,
    required this._changes,
    required this._clock,
    required this._removeWebhook,
  });

  final TelegramApi _api;
  final TelegramOutbound _outbound;
  final TelegramLive _live;
  final TelegramChanges _changes;
  final Clock _clock;
  final bool _removeWebhook;

  /// Telegram allows one getUpdates per bot at a time.
  final Mutex _receiving = Mutex();
  bool _running = false;
  TelegramReceiver? _receiver;
  int _conflicts = 0;

  @override
  Future<void> run(ChannelLink link, CancelToken cancel) async {
    _running = true;
    try {
      await _receiving.run(
        () => _receive(link, cancel, (receiver, account) async {
          await _publishCommands(link, account.id, cancel);
          if (_removeWebhook) await _deleteWebhook(cancel);
          // Asking without waiting shows at once that receiving works.
          await receiver.fetch(Duration.zero);
          link.connected(account);
          while (true) {
            cancel.throwIfCancelled();
            final asked = _clock.elapsed();
            final count = await receiver.fetch(_longPoll);
            _conflicts = 0;
            // A server that does not hold the request must not be hammered.
            if (count == 0 &&
                _clock.elapsed() - asked < const Duration(seconds: 1)) {
              await cancel.delay(const Duration(seconds: 1));
            }
          }
        }),
      );
    } finally {
      _running = false;
    }
  }

  @override
  Future<void> checkConnection() => _receiver?.check() ?? Future.value();

  @override
  Future<void> sync(ChannelLink link, CancelToken cancel) async {
    // While connected, everything that waits is being fetched already.
    if (_running) return;
    await _receiving.run(
      () => _receive(link, cancel, (receiver, _) async {
        // The request that finds nothing confirms what came before.
        for (var batches = 0; batches < 20; batches++) {
          if (await receiver.fetch(Duration.zero) == 0) break;
        }
        await receiver.stored;
      }),
    );
  }

  Future<void> _receive(
    ChannelLink link,
    CancelToken cancel,
    Future<void> Function(TelegramReceiver receiver, ChannelAccount account)
    body,
  ) async {
    TelegramReceiver? receiver;
    try {
      final (bot, account) = await identify(_api, cancel);
      receiver = _receiver = TelegramReceiver(
        api: _api,
        updates: TelegramUpdates(
          bot: bot,
          api: _api,
          clock: _clock,
          recall: link.recall,
          remember: link.remember,
          noteTopics: _live.noteTopics,
          commands: link.commands,
        ),
        link: link,
        clock: _clock,
        cancel: cancel,
      )..resume();
      await body(receiver, account);
    } on CancelledException {
      if (!cancel.isCancelled) rethrow;
    } on ServiceUnreachable catch (error) {
      throw ChannelProblem.passing(
        error.reason,
        fault: ChannelFault.unreachable,
      );
    } on TelegramConflict {
      throw ++_conflicts > _maxConflicts
          ? const ChannelProblem.needsOwner(
              'Another program is receiving the messages of this bot. Stop it, '
              'or create a separate bot for this phone in @BotFather.',
              fault: ChannelFault.usedElsewhere,
            )
          : const ChannelProblem.passing(
              'Another program asked for the messages of this bot.',
              fault: ChannelFault.usedElsewhere,
              retryAfter: Duration(seconds: 20),
            );
    } finally {
      _receiver = null;
      await receiver?.close();
    }
  }

  /// Offers the commands in the menu, when they differ from the last time.
  Future<void> _publishCommands(
    ChannelLink link,
    String botId,
    CancelToken cancel,
  ) async {
    final menu = menuOf(link.commands);
    final key = 'commands.$botId';
    final written = canonicalJson(menu);
    if (link.recall(key) == written ||
        (menu.isEmpty && link.recall(key) == null)) {
      return;
    }
    final reply = await _api.call(
      'setMyCommands',
      params: {'commands': menu},
      cancel: cancel,
    );
    if (reply is TelegramOk) {
      link.remember(key, written);
    } else if (reply is TelegramError) {
      _log.warning('The command menu was not set: ${reply.description}');
    }
  }

  Future<void> _deleteWebhook(CancelToken cancel) async {
    final reply = await _api.call('deleteWebhook', cancel: cancel);
    if (reply is TelegramError) throw reply.problem;
  }

  @override
  Future<SendOutcome> send(
    OutgoingMessage message, {
    String? preview,
    required CancelToken cancel,
  }) => _outbound.send(message, preview: preview, cancel: cancel);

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

/// Asks who the bot is. Throws a [ChannelProblem] when the token is wrong.
Future<(TelegramBot, ChannelAccount)> identify(
  TelegramApi api,
  CancelToken cancel,
) async {
  if (!api.hasToken) {
    throw const ChannelProblem.needsOwner(
      'Enter the bot token that @BotFather gave you.',
      fault: ChannelFault.incomplete,
    );
  }
  final reply = await api.call('getMe', cancel: cancel);
  if (reply is TelegramError) throw reply.problem;
  final me = (reply as TelegramOk).object;
  final id = me.integer('id');
  if (id == null) {
    throw const ChannelProblem.passing('Telegram did not say who the bot is.');
  }
  final username = me.str('username') ?? '';
  return (
    TelegramBot(
      id: id,
      usernames: {
        for (final name in [username, ...me.list('active_usernames')])
          if (name is String && name.isNotEmpty) name.toLowerCase(),
      },
    ),
    ChannelAccount(id: '$id', name: '@$username'),
  );
}

/// The commands as `setMyCommands` takes them: lowercase letters, digits and
/// underscores, at most 100.
List<JsonMap> menuOf(List<CommandInfo> commands) {
  final menu = <String, JsonMap>{};
  for (final command in commands) {
    final surfaces = command.surfaces;
    if (!surfaces.contains(Surface.directMessage) &&
        !surfaces.contains(Surface.group)) {
      continue;
    }
    final name = TelegramUpdates.menuName(command.name);
    if (!RegExp(r'^[a-z0-9_]{1,32}$').hasMatch(name) || menu.length >= 100) {
      continue;
    }
    final description = command.description.trim().isEmpty
        ? name
        : command.description.trim();
    menu[name] = {
      'command': name,
      'description': String.fromCharCodes(description.runes.take(256)),
    };
  }
  return [...menu.values];
}
