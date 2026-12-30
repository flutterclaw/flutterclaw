import 'package:fc_client/fc_client.dart' show MachineKind, Routine, RunByCron;
import 'package:fc_core/fc_core.dart' show asJsonMap;
import 'package:flutter/widgets.dart';

import '../../local/this_phone.dart';
import '../../words/words.dart';
import '../services/app_services.dart';
import '../state/live_watch.dart';
import 'address.dart';
import 'moved_notes.dart';

/// What [notices] of the move from version 1 mean on this phone as it is now. The
/// report is written once, and much of it is put right afterwards, by the user
/// or by a later start.
///
/// Only for use while building, like [LiveWatch.watch].
List<MovedNote> openNotes(
  BuildContext context,
  WidgetRef ref,
  List<MigrationNotice> notices,
) {
  final now = _Now(
    context,
    ref.watch(thisPhoneProvider),
    ref
            .watch(fleetProvider)
            .machines
            .watch(context)
            .where((machine) => machine.kind == MachineKind.phone)
            .firstOrNull
            ?.routines
            ?.all
            .watch(context) ??
        const [],
  );
  return movedNotes(
    [
      for (final notice in notices)
        if (now.isOpen(notice)) notice,
    ],
    context.words,
    now.nameOf,
    canWatchPlaces: now._places != PlaceAccess.unsupported,
    canControlScreen: ref.watch(factsProvider).canControlScreen,
  );
}

/// This phone, as far as the notices are about it.
final class _Now {
  _Now(BuildContext context, ThisPhone phone, this._routines)
    : _agents = phone.agents.all.watch(context),
      _accounts = phone.accounts.all.watch(context),
      _channels = phone.channels.all.watch(context),
      _services = phone.services.all.watch(context),
      _mail = phone.mail.all.watch(context),
      _searchKeys = phone.webSearch.state.watch(context).withKey,
      _places = phone.triggers.places.access.watch(context),
      _reach = phone.connections.status.watch(context).reach,
      _clients = phone.connections.clients.watch(context),
      _settings = phone.settings,
      nameOf = namesOn(phone, _routines) {
    _settings.all.watch(context);
  }

  final List<AgentProfile> _agents;
  final List<ProviderView> _accounts;
  final List<ChannelView> _channels;
  final List<McpServer> _services;
  final List<MailAccount> _mail;
  final Set<SearchService> _searchKeys;
  final PlaceAccess _places;
  final GatewayReach _reach;
  final List<ClientRecord> _clients;
  final PhoneSettings _settings;

  /// Empty until they are loaded.
  final List<Routine> _routines;
  final NameOf nameOf;

  /// Whether [notice] still holds. What only tells what became of the old data
  /// does so for good.
  bool isOpen(MigrationNotice notice) {
    final MigrationNotice(:kind, :values) = notice;
    String text(String key) => '${values[key] ?? ''}';
    final agent = _agents.where((it) => it.id == text('agent')).firstOrNull;
    // There is nothing to say about one that is gone.
    if (values.containsKey('agent') && agent == null) return false;
    final routine = _routines.where((it) => it.id == text('job')).firstOrNull;
    return switch (kind) {
      MigrationNoticeKind.settingsDamaged ||
      MigrationNoticeKind.fileUnreadable ||
      MigrationNoticeKind.chatDamaged ||
      MigrationNoticeKind.chatsMissing ||
      MigrationNoticeKind.attachmentsDamaged ||
      MigrationNoticeKind.memoryOverLimit ||
      MigrationNoticeKind.documentCut ||
      MigrationNoticeKind.skillUnreadable ||
      MigrationNoticeKind.actionCenterKept ||
      MigrationNoticeKind.automationLeftOut ||
      MigrationNoticeKind.searchServiceUnsupported ||
      MigrationNoticeKind.toolRuleDropped ||
      MigrationNoticeKind.pluginsLeftOut => true,
      MigrationNoticeKind.routinePaused =>
        routine != null && !routine.isEnabled && !routine.isDone,
      MigrationNoticeKind.heartbeatIsRoutine =>
        routine != null && routine.isEnabled == (values['isOn'] == true),
      MigrationNoticeKind.placeNeedsPermission =>
        routine != null && routine.isEnabled && _places != PlaceAccess.granted,
      MigrationNoticeKind.routineOnItsDays => switch (routine?.timing) {
        RunByCron(:final expression) => _hasDays(expression),
        _ => false,
      },
      MigrationNoticeKind.routinesMayGoOn => _routines.isNotEmpty,
      MigrationNoticeKind.channelNowAsks => _isPolicy('ask', text('channel')),
      MigrationNoticeKind.channelStaysOpen => _isPolicy(
        'open',
        text('channel'),
      ),
      MigrationNoticeKind.channelNowListed => _isPolicy(
        'allowlist',
        text('channel'),
      ),
      MigrationNoticeKind.channelGroupsGoOn =>
        _isSetUp(text('channel')) && _hasGroups(text('channel')),
      MigrationNoticeKind.channelUnsupported => !_isSetUp(text('channel')),
      MigrationNoticeKind.mcpServerAsks => _service(
        text('server'),
      ).any((it) => it.state == McpConnectionState.needsConsent),
      // It was not stored, so whoever enters it again makes another one.
      MigrationNoticeKind.mcpServerOff when values['reason'] == 'noAddress' =>
        !_services.any(
          (it) => _isSameName(it.title ?? it.name, text('server')),
        ),
      MigrationNoticeKind.mcpServerOff => _service(
        text('server'),
      ).any((it) => !it.isEnabled),
      MigrationNoticeKind.secretMissing => _isKeyMissing(
        text('kind'),
        text('name'),
      ),
      MigrationNoticeKind.mailAccountUnusable => !_mail.any(
        (it) => it.address == text('account'),
      ),
      // It is in no list, so whoever enters it again makes another one.
      MigrationNoticeKind.providerOff when values['reason'] == 'noAddress' =>
        !_accounts.any(
          (it) =>
              it.isConfigured &&
              _isSameName(it.name, nameOf(Named.provider, text('name'))),
        ),
      MigrationNoticeKind.providerOff => _account(
        text('name'),
      ).any((it) => !it.isConfigured),
      MigrationNoticeKind.addressNotEncrypted when values['kind'] == 'mcp' =>
        _service(text('name')).any((it) => it.isEnabled && _isExposed(it.url)),
      MigrationNoticeKind.addressNotEncrypted => _account(
        text('name'),
      ).any((it) => it.isConfigured && _isExposed(it.baseUrl)),
      MigrationNoticeKind.modelUnknown =>
        (agent == null ? _settings['model.default'] : agent.model) == null,
      MigrationNoticeKind.gatewayStaysOpen => _reach == GatewayReach.network,
      MigrationNoticeKind.gatewayKeyIsShort => _clients.any(
        (it) => it.label == oldKeyLabel,
      ),
    };
  }

  bool _isKeyMissing(String kind, String name) => switch (kind) {
    // A server that asks for no key works without the one that is missing, or
    // does not.
    'provider' => _account(name).any(
      (it) =>
          !it.isConfigured ||
          it.accountLabel == null && it.auth.contains(ProviderAuth.none),
    ),
    'channel' => !_isSetUp(name),
    'mcp' => _service(
      name,
    ).any((it) => !it.hasCredential && it.state != McpConnectionState.ready),
    'search' => !_searchKeys.any((it) => it.id == name),
    'email' => _mail.any((it) => it.address == name && !it.hasPassword),
    _ => true,
  };

  /// None when it was removed.
  Iterable<ProviderView> _account(String id) =>
      _accounts.where((it) => it.id == id);

  /// None when it was removed.
  Iterable<McpServer> _service(String name) =>
      _services.where((it) => it.name == name);

  bool _isSetUp(String channel) =>
      _channels.any((it) => it.id == channel && it.isConfigured);

  /// Whether [policy] still decides who may write to [channel].
  bool _isPolicy(String policy, String channel) =>
      _isSetUp(channel) &&
      (asJsonMap(_settings['channels.$channel'])?['dm_policy'] ?? 'ask') ==
          policy;

  /// Whether one of the groups of [channel] is on, or nobody knows them: on
  /// Discord each comes into the settings when somebody writes there.
  bool _hasGroups(String channel) {
    final groups = asJsonMap(
      asJsonMap(_settings['channels.$channel'])?['groups'],
    );
    return groups == null ||
        groups.values.any((group) => asJsonMap(group)?['enabled'] == true);
  }

  static bool _isExposed(Uri? address) =>
      address != null && GoodAddress(address).isExposed;

  /// Whether [expression] of cron leaves out days.
  static bool _hasDays(String expression) =>
      expression.trim().split(RegExp(r'\s+')).skip(2).any((it) => it != '*');

  /// Whether both are what somebody calls the same thing. Identifiers have fewer
  /// letters than the names they are made of.
  static bool _isSameName(String a, String b) => _bare(a) == _bare(b);

  static String _bare(String name) => name.toLowerCase().replaceAll(
    RegExp(r'[^\p{L}\p{N}]+', unicode: true),
    '',
  );
}
