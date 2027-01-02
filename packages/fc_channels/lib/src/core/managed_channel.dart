import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/channel_event.dart';
import '../adapter/channel_linking.dart';
import 'access_policy.dart';
import 'channel_config.dart';
import 'channel_environment.dart';
import 'channel_link_run.dart';
import 'channel_memo.dart';
import 'channel_names.dart';
import 'channel_rules.dart';
import 'event_memory.dart';
import 'inbox.dart';
import 'known_account.dart';
import 'known_people.dart';
import 'last_words.dart';
import 'old_chats.dart';
import 'open_adapter.dart';
import 'overheard.dart';
import 'owner_link.dart';
import 'prompt_desk.dart';
import 'sender_desk.dart';
import 'setup_check.dart';
import 'stop_notice.dart';
import 'stranger_brake.dart';
import 'supervisor.dart';
import 'thread_context.dart';
import 'thread_talks.dart';

final Logger _log = Logger('fc.channels');

/// One channel: its settings, its connection and what arrives on it.
final class ManagedChannel implements SupervisorListener, LinkOwner {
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
      _lastWords = LastWords(_env.runtime.storage, kind.id, _env.clock),
      _memo = ChannelMemo(_env.runtime.storage, kind.id);

  final ChannelKind kind;
  final ChannelEnvironment _env;
  final ChannelConfig config;
  final SenderDesk strangers;
  final EventMemory _memory;
  final LastWords _lastWords;
  final ChannelMemo _memo;
  late final ChannelNames _names = ChannelNames(
    _env.runtime.storage,
    kind.id,
    ids: _named,
    onChanged: _env.onChanged,
  );
  late final KnownPeople _people = KnownPeople(
    _env.runtime.storage,
    kind.id,
    named: _named,
    onChanged: _env.onChanged,
  );
  final Overheard _overheard = Overheard();
  late final ThreadTalks _talks = ThreadTalks(_memo, kind.traits);
  late final StrangerBrake _brake = StrangerBrake(
    _env.runtime,
    kind,
    clock: _env.clock,
  );
  late final OldChats _oldChats = OldChats(
    _env.runtime,
    kind.id,
    rules: () => config.rules,
    ownId: _ownId,
    isDenied: strangers.isDenied,
    isPrivate: _isPrivate,
    onMet: (message) {
      _learn(message);
      _env.onChanged();
    },
  );
  late final OwnerLink _ownerLink = OwnerLink(_env.clock);
  final Mutex _changes = Mutex();
  late final StopNotice _stopNotice = StopNotice(_env.runtime, kind);
  late final ChannelLinkRun _linking = ChannelLinkRun(this, _env.guard);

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
      threads: ThreadReader(
        _env.runtime,
        _env.outlets,
        mayWrite: (chat, sender) => mayWriteIn(chat, sender, config.rules),
      ),
      clock: _env.clock,
      onAccepted: (target, messageId) {
        if (config.rules.showsProgress) {
          unawaited(_env.outlets.markSeen(target, messageId));
        }
      },
    ),
    lastWords: _lastWords,
    strangers: strangers,
    ownerLink: _ownerLink,
    // Whose name is only kept now that the settings name them.
    onOwner: _learn,
    brake: _brake,
    oldChats: _oldChats,
    talks: _talks,
    questions: _env.questions,
    outlets: _env.outlets,
    guard: _env.guard,
    rules: () => config.rules,
    ownId: _ownId,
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

  /// What the groups were called that the owner could choose from last. Those they
  /// do not add are not kept.
  Map<String, String> _titles = const {};

  late final KnownAccount _account = KnownAccount(
    _env.runtime.storage,
    kind.id,
    clock: _env.clock,
  );

  /// Also before the first connection of this process.
  String? _ownId() => supervisor.account?.id ?? _account.id;

  /// Where the messenger does not say it, each chat counts as private.
  Future<bool> _isPrivate(String chatId) => supervisor.request(
    (adapter, cancel) => adapter is KnowsChats
        ? (adapter as KnowsChats).isPrivate(chatId, cancel: cancel)
        : Future.value(true),
    isAboutMessage: true,
  );

  /// What the owner has to do something about.
  ChannelProblem? get _problem => supervisor.phase == ConnectionPhase.needsOwner
      ? supervisor.problem
      : supervisor.limitation;

  ChannelView get view => ChannelView(
    id: kind.id,
    name: kind.name,
    isConfigured: _isSetUp,
    isEnabled: config.rules.isEnabled,
    state: switch (supervisor.phase) {
      ConnectionPhase.off => 'off',
      ConnectionPhase.connecting => 'connecting',
      ConnectionPhase.connected => 'connected',
      ConnectionPhase.reconnecting => 'reconnecting',
      ConnectionPhase.needsOwner => 'needs_attention',
    },
    accountName: supervisor.account?.name ?? _account.name,
    detail: _problem?.message,
    fault: _problem?.fault,
    faultDetails: _problem?.details ?? const [],
    lastActivityAt: _latest(inbox.lastActivityAt, _lastSentAt),
    pendingPairings: strangers.requests
        .where((request) => !request.isAnswered)
        .length,
    names: _names.known,
    unclaimed: config.rules.saysOwners || !_isSetUp
        ? const []
        : [
            ...{...config.rules.allowFrom, ..._oldChats.people},
          ],
    isOwnerKnown: config.rules.saysOwners,
    changes: kind.traits.changes,
    listsGroups: kind.traits.listsGroups,
  );

  static DateTime? _latest(DateTime? a, DateTime? b) =>
      a == null || (b != null && b.isAfter(a)) ? b : a;

  /// Whether [change] is about a message of the account that is connected.
  bool isOfAccount(MessageChange change) =>
      change.at == null || !_account.isNewerThan(change.at!);

  void noteSent() => _lastSentAt = _env.clock.now();

  Future<void> start() => _changes.run(() async {
    await _readSecrets();
    // The settings can have changed while the app was closed.
    _settle();
    await _apply(force: true);
  });

  /// Whether the owner has set it up, as far as the keychain can tell now.
  bool get _isSetUp => config.isComplete || _isLocked;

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
    _ownerLink.settle(config.rules);
    // WhatsApp would be on the number of the owner without any settings.
    if (config.rules.saysOwners && _isSetUp) _oldChats.forgetPeople();
    // One of them may have been added.
    _names
      ..learnAll(_titles)
      ..settle();
    _people.settle();
  }

  /// Follows a change of the configuration, whoever made it.
  Future<void> follow() async {
    _settle();
    if (_isConfiguring || _life.isCancelled) return;
    await _changes.run(() => _apply(force: false));
  }

  /// Something changed on the phone: it may have been unlocked.
  Future<void> retryLocked() async {
    // What a link consists of is opened by the adapter, which then says it.
    bool isKept() => supervisor.problem?.fault == ChannelFault.phoneLocked;
    if ((!_isLocked && !isKept()) || _life.isCancelled) return;
    await _changes.run(() async {
      if (_isLocked) await _readSecrets();
      await _apply(force: isKept());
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
      _env.setupWith(settings, secrets, rules: () => config.rules);

  /// Changes settings and secrets. What concerns the connection is checked with
  /// the service first, and nothing changes when that fails, unless the service
  /// cannot be asked now and the owner [canWait].
  Future<void> configure(
    JsonMap settings,
    Map<String, String?> secrets, {
    required bool canWait,
  }) => _change(() async {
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
      if (kind case final LinkedChannelKind kind when config.isComplete) {
        _connectedWith = null;
        await supervisor.stop();
        try {
          await _linking.end(kind, _setup(config.settings, config.secrets));
        } on RuntimeRefusal {
          await _apply(force: true);
          rethrow;
        }
      }
    }
    ChannelAccount? account;
    final isUsable = concernsConnection && missing == null;
    if (isUsable) {
      final setup = _setup(nextSettings, nextSecrets);
      try {
        account = await checkSetup(kind, setup, _life);
      } on RuntimeRefusal catch (refusal) {
        if (!canWait || !isAboutReaching(refusal)) rethrow;
      }
    }
    await _store({
      ...settings,
      // Somebody who fills in a token wants to use it.
      if (isUsable && nextSettings['enabled'] == null) 'enabled': true,
    }, nextSecrets);
    if (account != null) {
      if (_account.isOther(account)) {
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

  /// See `ChannelHub.groupsOf`.
  Future<List<ChannelGroup>> groups() async {
    try {
      final groups = await supervisor.request<List<ChannelGroup>>(
        (adapter, cancel) => adapter is ListsGroups
            ? (adapter as ListsGroups).groups(cancel: cancel)
            : Future.value(const []),
      );
      _titles = {for (final group in groups) group.id: group.title};
      return groups;
    } on Exception catch (error, stack) {
      throw refusalOf(error, stack, channel: kind.id);
    }
  }

  /// Makes a change of the owner, for which a link in the making gives way.
  Future<void> _change(Future<void> Function() body) {
    _linking.giveUp();
    return _changes.run(body);
  }

  /// Stores without following what is stored.
  Future<void> _store(JsonMap settings, Map<String, String> secrets) async {
    _isConfiguring = true;
    try {
      await config.store(settings, secrets);
    } finally {
      _isConfiguring = false;
    }
  }

  /// Links an account, with the fields the owner chose in [settings].
  Stream<ChannelLinkStep> link(LinkRequest request, JsonMap settings) {
    final kind = this.kind;
    if (kind is! LinkedChannelKind) {
      throw RuntimeRefusal(
        RefusalReason.invalidParams,
        field: 'channel',
        detail: '${kind.name} is not connected with a link.',
      );
    }
    config.validate(settings, const {});
    return _linking.start(kind, request, settings);
  }

  @override
  Future<void> whileDisconnected(
    Future<void> Function(JsonMap before, ChannelSetup setup) body,
  ) => _changes.run(() async {
    if (_life.isCancelled) throw const CancelledException('closing');
    _connectedWith = null;
    await supervisor.stop();
    try {
      await body(config.settings, _setup(config.settings, config.secrets));
    } finally {
      await _apply(force: true);
      _env.onChanged();
    }
  });

  @override
  Future<void> take(JsonMap settings, ChannelAccount account) async {
    await _store({...settings, 'enabled': true}, config.secrets);
    _adoptAccount(account);
    _settle();
  }

  /// What was remembered about another account means nothing for this one.
  void _adoptAccount(ChannelAccount account) {
    if (_account.isOther(account)) {
      _memo.clear();
      _memory.clear();
      _lastWords.clear();
      strangers.clear();
      _ownerLink.clear();
      _brake.clear();
      _oldChats.clear();
      _talks.clear();
      _names.clear();
      _people.clear();
    }
    _account.keep(account);
  }

  /// Turning it on again also tries again after a problem that needed the owner.
  Future<void> setEnabled({required bool enabled}) => _change(() async {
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
    await _change(supervisor.stop);
    if (kind case final LinkedChannelKind kind) await kind.close();
    // A command such as /compress can wait for a model.
    if (!await isWithin(_env.patience, inbox.settled)) {
      _log.info('${kind.id}: a command is still running');
    }
  }

  @override
  Future<void> onEvent(ChannelEvent event, CancelToken cancel) async {
    _learn(event);
    await inbox.receive(event, cancel);
  }

  void _learn(ChannelEvent event) {
    _names.learn(event);
    _people.learn(event);
  }

  /// Everybody the owner sees with this channel.
  Set<String> _named() => {...config.rules.ids, ..._oldChats.people};

  /// See `ChannelHub.chatMeant`.
  ({String id, String name})? chatMeant(String text) => switch (kind) {
    final NamesChats kind => kind.chatMeant(text),
    _ => null,
  };

  /// See `ChannelHub.idsOf`.
  Set<String> idsOf(Set<String>? people) {
    final rules = config.rules;
    final meant =
        people ??
        {
          ...rules.owners,
          // Their chat with themselves, also before they have written there.
          if (config.settings[LinkedChannelKind.accountKey] case final account?
              when rules.isOwnersAccount)
            '$account',
        };
    return _people.idsOf({
      for (final id in meant) ...{id, ?chatMeant(id)?.id},
    });
  }

  /// The other ids of whoever writes as [sender].
  Set<String> aliasesOf(String sender) => _people.aliasesOf(sender);

  /// Answers the request of somebody unknown. False when it is not one of this
  /// channel.
  Future<bool> decide(
    String requestId, {
    required bool allow,
    bool? isOwner,
  }) async {
    final request = strangers.requests
        .where((request) => request.id == requestId)
        .firstOrNull;
    if (request == null) return false;
    // Whoever may write now is among those who could be the owner anyway.
    _oldChats.forget(
      await strangers.decide(requestId, allow: allow, isOwner: isOwner),
    );
    _names.learnAll({request.senderId: request.senderName});
    return true;
  }

  /// See `LocalChannelHub.makeOwnerCode`.
  String makeOwnerCode() {
    if (!kind.traits.canStartWithCode) {
      throw RuntimeRefusal(
        RefusalReason.invalidParams,
        field: 'channel',
        detail: 'A link to ${kind.name} cannot hold a code.',
      );
    }
    return _ownerLink.make(config.rules);
  }

  @override
  void onConnected(ChannelAccount account) {
    _adoptAccount(account);
    _env.onConnected(kind.id);
  }

  @override
  void onEnding() => inbox.flush();

  @override
  void onPhase() {
    final phase = supervisor.phase;
    // Whatever happens at the end is of no news, and nothing can be stored any more.
    if (!_life.isCancelled) {
      _stopNotice.look(
        _problem,
        isOver:
            phase == ConnectionPhase.connected || phase == ConnectionPhase.off,
      );
    }
    _env.onChanged();
  }

  @override
  List<CommandInfo> get commands => _commandsOf(canApprove: false);

  @override
  List<CommandInfo> get allCommands => _commandsOf(canApprove: true);

  /// What somebody can use in a direct chat, who is the owner if they
  /// [canApprove].
  List<CommandInfo> _commandsOf({required bool canApprove}) =>
      _env.runtime.commands.commandsFor(
        Principal(
          id: '${kind.id}:',
          surface: Surface.directMessage,
          canApprove: canApprove,
        ),
        agentId: switch (config.rules.agentId) {
          null => _env.runtime.agents.defaultAgent.id,
          final id => _env.runtime.agents.find(id)?.id,
        },
      );
}
