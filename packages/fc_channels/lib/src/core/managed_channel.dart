import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/channel_event.dart';
import 'channel_config.dart';
import 'channel_environment.dart';
import 'channel_memo.dart';
import 'channel_names.dart';
import 'channel_rules.dart';
import 'chat_origin.dart';
import 'event_memory.dart';
import 'inbox.dart';
import 'open_adapter.dart';
import 'overheard.dart';
import 'prompt_desk.dart';
import 'sender_desk.dart';
import 'supervisor.dart';

final Logger _log = Logger('fc.channels');

/// One channel: its settings, its connection and what arrives on it.
final class ManagedChannel implements SupervisorListener {
  ManagedChannel(this.kind, this._env)
    : config = ChannelConfig(_env.runtime, kind),
      strangers = SenderDesk(
        _env.runtime,
        channel: kind.id,
        name: kind.name,
        clock: _env.clock,
        random: _env.random,
        onChanged: _env.onChanged,
      ),
      _memory = EventMemory(_env.runtime.storage, kind.id),
      _memo = ChannelMemo(_env.runtime.storage, kind.id);

  final ChannelKind kind;
  final ChannelEnvironment _env;
  final ChannelConfig config;
  final SenderDesk strangers;
  final EventMemory _memory;
  final ChannelMemo _memo;
  late final ChannelNames _names = ChannelNames(
    _env.runtime.storage,
    kind.id,
    rules: () => config.rules,
    onChanged: _env.onChanged,
  );
  final Overheard _overheard = Overheard();
  final Mutex _changes = Mutex();

  late final Supervisor supervisor = Supervisor(
    kind: kind,
    memo: _memo,
    status: () => _env.runtime.host.status,
    longestRetry: () => _env.runtime.energy.state.limits.longestRetry,
    listener: this,
    clock: _env.clock,
    random: _env.random,
    patience: _env.patience,
  );

  late final Inbox inbox = Inbox(
    _env.runtime,
    desk: PromptDesk(
      _env.runtime,
      channel: kind.id,
      channelName: kind.name,
      memory: _memory,
      origins: _env.origins,
      watch: _env.watch,
      overheard: _overheard,
      onAccepted: (target, messageId) {
        if (config.rules.showsProgress) {
          unawaited(_env.outlets.markSeen(target, messageId));
        }
      },
    ),
    strangers: strangers,
    questions: _env.questions,
    outlets: _env.outlets,
    guard: _env.guard,
    rules: () => config.rules,
    ownId: () => _accountId,
    clock: _env.clock,
    partsWindow: _env.partsWindow,
  );

  /// With what the running adapter was opened; null while there is none.
  String? _connectedWith;
  bool _isConfiguring = false;

  /// Cancelled by [close].
  final CancelToken _life = CancelToken();

  /// Set when the keychain could not be read, so that nobody is told that the
  /// channel is not set up.
  bool _isLocked = false;
  DateTime? _lastSentAt;

  String get _accountKey => 'channels.${kind.id}.account';
  String get _nameKey => 'channels.${kind.id}.account_name';

  /// The account, also before the first connection of this process.
  String? get _accountId =>
      supervisor.account?.id ?? _env.runtime.storage.read(_accountKey);

  /// What the owner has to do something about.
  ChannelProblem? get _problem => supervisor.phase == ConnectionPhase.needsOwner
      ? supervisor.problem
      : supervisor.limitation;

  ChannelView get view => ChannelView(
    id: kind.id,
    name: kind.name,
    isConfigured: config.isComplete || _isLocked,
    isEnabled: config.rules.isEnabled,
    state: switch (supervisor.phase) {
      ConnectionPhase.off => 'off',
      ConnectionPhase.connecting => 'connecting',
      ConnectionPhase.connected => 'connected',
      ConnectionPhase.reconnecting => 'reconnecting',
      ConnectionPhase.needsOwner => 'needs_attention',
    },
    accountName:
        supervisor.account?.name ?? _env.runtime.storage.read(_nameKey),
    detail: _problem?.message,
    fault: _problem?.fault,
    faultDetails: _problem?.details ?? const [],
    lastActivityAt: _latest(inbox.lastActivityAt, _lastSentAt),
    pendingPairings: strangers.requests.length,
    names: _names.known,
    unclaimed: config.rules.saysOwners
        ? const []
        : config.rules.allowFrom.toList(),
  );

  static DateTime? _latest(DateTime? a, DateTime? b) =>
      a == null || (b != null && b.isAfter(a)) ? b : a;

  void noteSent() => _lastSentAt = _env.clock.now();

  Future<void> start() => _changes.run(() async {
    await _readSecrets();
    await _apply(force: true);
  });

  Future<void> _readSecrets() async {
    try {
      await config.loadSecrets();
      _isLocked = false;
    } on Exception catch (error) {
      _isLocked = true;
      _log.warning('${kind.id}: the keychain is closed: ${error.runtimeType}');
    }
  }

  void _settle() {
    strangers.settle(config.rules);
    _names.settle();
  }

  /// Follows a change of the configuration, whoever made it.
  Future<void> follow() async {
    _settle();
    if (_isConfiguring || _life.isCancelled) return;
    await _changes.run(() => _apply(force: false));
  }

  /// Something changed on the phone: it may have been unlocked.
  Future<void> retryLocked() async {
    if (!_isLocked || _life.isCancelled) return;
    await _changes.run(() async {
      await _readSecrets();
      await _apply(force: false);
    });
  }

  /// Connects or disconnects as the settings say. With [force] a connection
  /// that has not changed is made anew.
  Future<void> _apply({required bool force}) async {
    if (_life.isCancelled) return;
    final rules = config.rules;
    if (rules.isEnabled && _isLocked) {
      _connectedWith = null;
      return supervisor.stop(
        problem: ChannelProblem.needsOwner(
          'Unlock the phone so that ${kind.name} can sign in.',
          fault: ChannelFault.phoneLocked,
        ),
      );
    }
    if (!rules.isEnabled || !config.isComplete) {
      if (_connectedWith == null && supervisor.phase == ConnectionPhase.off) {
        return;
      }
      _connectedWith = null;
      return supervisor.stop();
    }
    if (rules.agentId case final id?
        when _env.runtime.agents.find(id) == null) {
      _connectedWith = null;
      return supervisor.stop(
        problem: ChannelProblem.needsOwner(
          '${id.isEmpty ? 'The agent was deleted' : 'The agent "$id" does not exist'}. '
          'Choose another one for ${kind.name}.',
          fault: ChannelFault.agentMissing,
          details: [if (id.isNotEmpty) id],
        ),
      );
    }
    final digest = config.connectionDigest;
    if (!force && digest == _connectedWith) return;
    _connectedWith = digest;
    await supervisor.start(_setup(config.settings, config.secrets));
  }

  ChannelSetup _setup(JsonMap settings, Map<String, String> secrets) =>
      ChannelSetup(
        settings: settings,
        secrets: secrets,
        http: _env.http,
        clock: _env.clock,
        phrases: () => _env.runtime.say,
        random: _env.random,
      );

  /// Changes settings and secrets. What concerns the connection is checked with
  /// the service first, and nothing changes when that fails.
  Future<void> configure(
    JsonMap settings,
    Map<String, String?> secrets,
  ) => _changes.run(() async {
    config.validate(settings, secrets);
    if (_isLocked) await _readSecrets();
    if (_isLocked) {
      throw RuntimeRefusal(
        RefusalReason.executionNotReady,
        detail: 'Unlock the phone first.',
        data: ChannelFault.phoneLocked.toData(),
      );
    }
    final nextSettings = config.withSettings(settings);
    final nextSecrets = config.withSecrets(secrets);
    final missing = config.missingIn(nextSettings, nextSecrets);
    final concernsConnection =
        secrets.isNotEmpty ||
        settings.keys.any((key) => !ChannelRules.keys.contains(key));
    if (concernsConnection && missing != null) {
      final isRemoved =
          (secrets.containsKey(missing.key) && secrets[missing.key] == null) ||
          (settings.containsKey(missing.key) && settings[missing.key] == null);
      if (!isRemoved) throw config.missing(missing);
    }
    ChannelAccount? account;
    if (concernsConnection && missing == null) {
      account = await _verify(_setup(nextSettings, nextSecrets));
    }
    _isConfiguring = true;
    try {
      await config.store({
        ...settings,
        // Somebody who fills in a token wants to use it.
        if (account != null && nextSettings['enabled'] == null) 'enabled': true,
      }, nextSecrets);
    } finally {
      _isConfiguring = false;
    }
    if (account != null) {
      if (_isOtherAccount(account)) {
        // Whatever still arrives for the old one must not be remembered.
        _connectedWith = null;
        await supervisor.stop();
      }
      _adoptAccount(account);
    }
    _settle();
    await _apply(force: concernsConnection);
    _env.onChanged();
  });

  Future<ChannelAccount> _verify(ChannelSetup setup) async {
    final cancel = _life.child();
    try {
      return await cancel
          .race(kind.verify(setup, cancel))
          .timeout(
            const Duration(seconds: 30),
            onTimeout: () {
              cancel.cancel('timeout');
              throw const ChannelProblem.passing(
                'The service did not answer in time.',
                fault: ChannelFault.noAnswer,
              );
            },
          );
    } on ChannelProblem catch (problem) {
      throw RuntimeRefusal(
        problem.needsOwner
            ? RefusalReason.invalidParams
            : RefusalReason.executionNotReady,
        detail: problem.message,
        data: problem.fault.toData(problem.details),
      );
    } on CancelledException {
      throw const RuntimeRefusal(RefusalReason.runtimeDraining);
    } on Object catch (error, stack) {
      _log.severe('${kind.id}: the check failed', error.runtimeType, stack);
      throw const RuntimeRefusal(
        RefusalReason.executionNotReady,
        detail: 'The settings could not be checked.',
      );
    } finally {
      cancel.dispose();
    }
  }

  bool _isOtherAccount(ChannelAccount account) {
    final known = _env.runtime.storage.read(_accountKey);
    return known != null && known != account.id;
  }

  /// What was remembered about another account means nothing for this one.
  void _adoptAccount(ChannelAccount account) {
    final storage = _env.runtime.storage;
    if (_isOtherAccount(account)) {
      _memo.clear();
      _memory.clear();
      strangers.clear();
      _names.clear();
    }
    if (storage.read(_accountKey) != account.id) {
      storage.write(_accountKey, account.id);
    }
    if (storage.read(_nameKey) != account.name) {
      storage.write(_nameKey, account.name);
    }
  }

  /// Turning it on again also tries again after a problem that needed the owner.
  Future<void> setEnabled({required bool enabled}) => _changes.run(() async {
    if (enabled && !config.isComplete && !_isLocked) {
      throw RuntimeRefusal(
        RefusalReason.invalidParams,
        detail: 'Set up ${kind.name} first.',
        data: ChannelFault.incomplete.toData(),
      );
    }
    _isConfiguring = true;
    try {
      await _env.runtime.config.patch({
        'channels': {
          kind.id: {'enabled': enabled},
        },
      });
    } finally {
      _isConfiguring = false;
    }
    await _apply(force: _problem != null);
    _env.onChanged();
  });

  Future<void> close() async {
    _life.cancel('closing');
    await _changes.run(supervisor.stop);
    // A command such as /compress can wait for a model.
    if (!await isWithin(_env.patience, inbox.settled)) {
      _log.info('${kind.id}: a command is still running');
    }
  }

  @override
  Future<void> onEvent(ChannelEvent event, CancelToken cancel) async {
    _names.learn(event);
    await inbox.receive(event, cancel);
  }

  /// Answers the request of somebody unknown. False when it is not one of this
  /// channel.
  Future<bool> decide(String requestId, {required bool allow}) async {
    final request = strangers.requests
        .where((request) => request.id == requestId)
        .firstOrNull;
    if (request == null) return false;
    await strangers.decide(requestId, allow: allow);
    _names.learnAll({request.senderId: request.senderName});
    return true;
  }

  @override
  void onConnected(ChannelAccount account) {
    _adoptAccount(account);
    _env.onConnected(kind.id);
  }

  @override
  void onEnding() => inbox.flush();

  @override
  void onPhase() => _env.onChanged();

  @override
  List<CommandInfo> get commands {
    final rules = config.rules;
    return _env.runtime.commands.commandsFor(
      principalOf(kind.id, const SenderRef(id: ''), ChatKind.direct, rules),
      agentId: switch (rules.agentId) {
        null => _env.runtime.agents.defaultAgent.id,
        final id => _env.runtime.agents.find(id)?.id,
      },
    );
  }
}
