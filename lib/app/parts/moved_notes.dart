import 'package:fc_client/fc_client.dart' show Routine;
import 'package:fc_core/fc_core.dart' show joinSentences;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/foundation.dart' show immutable;

import '../../local/this_phone.dart';
import '../../words/words.dart';
import '../navigation/place.dart';
import '../services/linux_home.dart';

/// Something about the move from version 1 that the user should know.
@immutable
final class MovedNote {
  const MovedNote(
    this.icon,
    this.title,
    this.text, {
    this.providerId,
    this.routineId,
    this.settings = const [],
  });

  final FcIcon icon;
  final String title;
  final String text;

  /// The account that needs its key again.
  final String? providerId;

  /// The routine to look at.
  final String? routineId;

  /// The page of the settings where something can be done about it. Empty when
  /// there is none.
  final List<Spot> settings;
}

/// What an id is called.
enum Named { agent, provider, channel, routine }

typedef NameOf = String Function(Named kind, String id);

/// The names that are known on [phone]. An id that nobody has any more begins
/// with a capital letter instead.
NameOf namesOn(ThisPhone phone, List<Routine> routines) => (kind, id) {
  final known = switch (kind) {
    Named.agent =>
      phone.agents.all.value.where((a) => a.id == id).firstOrNull?.name,
    Named.provider =>
      phone.accounts.all.value.where((a) => a.id == id).firstOrNull?.name ??
          // One without an address is in no list.
          switch (phone.settings['providers.$id.name']) {
            final String name => name,
            _ => null,
          },
    Named.channel =>
      phone.channels.all.value.where((c) => c.id == id).firstOrNull?.name,
    Named.routine => routines.where((r) => r.id == id).firstOrNull?.name,
  };
  if (known != null || id.isEmpty) return known ?? id;
  return id[0].toUpperCase() + id.substring(1);
};

/// Puts [notices] into words. The same thing about several chats, files or
/// routines is said once, with their number.
List<MovedNote> movedNotes(
  List<MigrationNotice> notices,
  Words words,
  NameOf nameOf, {
  bool canWatchPlaces = true,
  bool canControlScreen = true,
}) {
  final groups = <(MigrationNoticeKind, Object?), List<MigrationNotice>>{};
  for (final notice in notices) {
    groups.putIfAbsent((notice.kind, _groupOf(notice)), () => []).add(notice);
  }
  return [
    for (final group in groups.values)
      ?_noteOf(
        group,
        words,
        nameOf,
        canWatchPlaces: canWatchPlaces,
        canControlScreen: canControlScreen,
      ),
  ];
}

/// Notices of one kind stand together when this is the same.
Object? _groupOf(MigrationNotice notice) => switch (notice.kind) {
  MigrationNoticeKind.settingsDamaged ||
  MigrationNoticeKind.fileUnreadable ||
  MigrationNoticeKind.chatDamaged ||
  MigrationNoticeKind.chatsMissing ||
  MigrationNoticeKind.attachmentsDamaged ||
  MigrationNoticeKind.gatewayStaysOpen ||
  MigrationNoticeKind.gatewayKeyIsShort => null,
  MigrationNoticeKind.heartbeatIsRoutine => notice.values['isOn'] == true,
  MigrationNoticeKind.memoryOverLimit ||
  MigrationNoticeKind.documentCut => notice.values['agent'],
  MigrationNoticeKind.routinePaused => notice.values['reason'],
  _ => notice,
};

MovedNote? _noteOf(
  List<MigrationNotice> group,
  Words words,
  NameOf nameOf, {
  required bool canWatchPlaces,
  required bool canControlScreen,
}) {
  final MigrationNotice(:kind, :values) = group.first;
  String text(String key) => '${values[key] ?? ''}';
  String agent() => nameOf(Named.agent, text('agent'));
  String channel() => nameOf(Named.channel, text('channel'));
  int sum(String key) => group.fold(
    0,
    (sum, notice) => sum + ((notice.values[key] as num?)?.toInt() ?? 0),
  );
  return switch (kind) {
    MigrationNoticeKind.settingsDamaged => MovedNote(
      FcIcon.settings,
      words.welcomeNoteSettings,
      values['recovered'] == true
          ? words.welcomeNoteSettingsCopy
          : words.welcomeNoteSettingsLost,
    ),
    MigrationNoticeKind.fileUnreadable => MovedNote(
      FcIcon.files,
      words.welcomeNoteFiles(group.length),
      words.welcomeNoteFilesAbout,
    ),
    MigrationNoticeKind.chatDamaged => MovedNote(
      FcIcon.chats,
      words.welcomeNoteChats(group.length),
      words.welcomeNoteChatsAbout,
    ),
    MigrationNoticeKind.chatsMissing => MovedNote(
      FcIcon.chats,
      words.welcomeNoteChatsGone(sum('count')),
      words.welcomeNoteChatsGoneAbout,
    ),
    MigrationNoticeKind.attachmentsDamaged => MovedNote(
      FcIcon.image,
      words.welcomeNoteAttachments(sum('count')),
      words.welcomeNoteAttachmentsAbout,
    ),
    MigrationNoticeKind.memoryOverLimit => MovedNote(
      FcIcon.memory,
      words.welcomeNoteMemory(agent()),
      words.welcomeNoteMemoryAbout(sum('count')),
    ),
    MigrationNoticeKind.documentCut => MovedNote(
      FcIcon.document,
      words.welcomeNoteCut(agent()),
      words.welcomeNoteCutAbout,
    ),
    MigrationNoticeKind.skillUnreadable => MovedNote(
      FcIcon.skill,
      words.welcomeNoteSkill(text('skill')),
      words.welcomeNoteSkillAbout,
    ),
    MigrationNoticeKind.routinePaused => MovedNote(
      FcIcon.routines,
      words.welcomeNoteRoutines(group.length),
      switch (values['reason']) {
        'noTask' => words.welcomeNoteRoutinesNoTask,
        'neverRan' => words.welcomeNoteRoutinesNeverRan,
        _ => words.welcomeNoteRoutinesAbout(text('reason')),
      },
      routineId: group.length == 1 && values.containsKey('job')
          ? text('job')
          : null,
    ),
    MigrationNoticeKind.heartbeatIsRoutine => MovedNote(
      FcIcon.routines,
      words.welcomeNoteHeartbeat,
      values['isOn'] == true
          ? words.welcomeNoteHeartbeatOn
          : words.welcomeNoteHeartbeatAbout,
      routineId: group.length == 1 && values.containsKey('job')
          ? text('job')
          : null,
    ),
    MigrationNoticeKind.placeNeedsPermission => MovedNote(
      FcIcon.location,
      words.welcomeNotePlace(nameOf(Named.routine, text('job'))),
      canWatchPlaces
          ? words.welcomeNotePlaceAbout
          : words.welcomeNotePlaceMissing,
      routineId: text('job'),
    ),
    MigrationNoticeKind.automationLeftOut => MovedNote(
      FcIcon.routines,
      words.welcomeNoteLeftOut(text('name')),
      words.welcomeNoteLeftOutAbout(text('reason')),
    ),
    MigrationNoticeKind.routineOnItsDays => MovedNote(
      FcIcon.routines,
      words.welcomeNoteDays(nameOf(Named.routine, text('job'))),
      words.welcomeNoteDaysAbout,
      routineId: text('job'),
    ),
    MigrationNoticeKind.routinesMayGoOn => MovedNote(
      FcIcon.unlock,
      words.welcomeNoteGoOn,
      joinSentences([
        words.welcomeNoteGoOnAbout,
        if (canControlScreen) words.welcomeNoteGoOnApps,
      ]),
    ),
    MigrationNoticeKind.channelNowAsks => MovedNote(
      FcIcon.approval,
      words.welcomeNoteAsks(channel()),
      words.welcomeNoteAsksAbout,
      settings: [ChannelSpot(text('channel'))],
    ),
    MigrationNoticeKind.channelStaysOpen => MovedNote(
      FcIcon.profile,
      words.welcomeNoteOpen(channel()),
      words.welcomeNoteOpenAbout,
      settings: [ChannelSpot(text('channel'))],
    ),
    MigrationNoticeKind.channelNowListed => MovedNote(
      FcIcon.profile,
      words.welcomeNoteListed(channel()),
      words.welcomeNoteListedAbout,
      settings: [ChannelSpot(text('channel'))],
    ),
    MigrationNoticeKind.channelGroupsGoOn => MovedNote(
      FcIcon.message,
      words.welcomeNoteGroups(channel()),
      words.welcomeNoteGroupsAbout,
      settings: [ChannelSpot(text('channel'))],
    ),
    MigrationNoticeKind.channelUnsupported => MovedNote(
      FcIcon.message,
      words.welcomeNoteChannel(channel()),
      words.welcomeNoteChannelAbout,
      settings: [ChannelSpot(text('channel'))],
    ),
    MigrationNoticeKind.mcpServerAsks => MovedNote(
      FcIcon.connection,
      words.welcomeNoteService(text('server')),
      words.welcomeNoteServiceAbout,
      settings: [const ServicesSpot(), ServiceSpot(text('server'))],
    ),
    MigrationNoticeKind.mcpServerOff => MovedNote(
      FcIcon.connection,
      words.welcomeNoteOff(text('server')),
      switch (values['reason']) {
        'headers' => words.welcomeNoteOffHeaders,
        'noAddress' => words.channelsNotAddress,
        // From 2.0.0, about one that the user has changed since.
        _ => words.welcomeNoteOffAddress,
      },
      settings: [
        const ServicesSpot(),
        // One without an address was not stored.
        if (values['reason'] != 'noAddress') ServiceSpot(text('server')),
      ],
    ),
    // The key of the gateway is made anew, for whoever connects.
    MigrationNoticeKind.secretMissing when values['kind'] == 'gateway' => null,
    MigrationNoticeKind.secretMissing when values['kind'] == 'email' =>
      MovedNote(
        FcIcon.mail,
        words.welcomeNoteMailPassword(text('name')),
        words.welcomeNoteMailPasswordAbout,
        settings: const [EmailSpot()],
      ),
    MigrationNoticeKind.secretMissing => MovedNote(
      FcIcon.key,
      words.welcomeNoteKey(switch (values['kind']) {
        'provider' => nameOf(Named.provider, text('name')),
        'channel' => nameOf(Named.channel, text('name')),
        'search' => nameOf(Named.provider, text('name')),
        _ => text('name'),
      }),
      words.welcomeNoteKeyAbout,
      providerId: values['kind'] == 'provider' ? text('name') : null,
      settings: switch (values['kind']) {
        'channel' => [ChannelSpot(text('name'))],
        'mcp' => const [ServicesSpot()],
        'search' => const [WebSearchSpot()],
        _ => const [],
      },
    ),
    MigrationNoticeKind.mailAccountUnusable => MovedNote(
      FcIcon.mail,
      words.welcomeNoteMail,
      words.welcomeNoteMailAbout,
      settings: const [EmailSpot()],
    ),
    MigrationNoticeKind.providerOff => MovedNote(
      FcIcon.server,
      words.welcomeNoteOff(nameOf(Named.provider, text('name'))),
      switch (values['reason']) {
        'password' => words.accountsAddressPassword,
        'query' => words.servicesSearchOnlyServer,
        'noAddress' => words.channelsNotAddress,
        // From 2.0.0, about one that the user has changed since.
        _ => words.welcomeNoteOffAddress,
      },
      settings: [
        // There is no page for one without an address.
        if (values['reason'] == 'noAddress')
          const AccountsSpot()
        else
          AccountSpot(text('name')),
      ],
    ),
    MigrationNoticeKind.addressNotEncrypted when values['kind'] == 'mcp' =>
      MovedNote(
        FcIcon.unlock,
        text('name'),
        words.welcomeNoteOffAddress,
        settings: [const ServicesSpot(), ServiceSpot(text('name'))],
      ),
    MigrationNoticeKind.addressNotEncrypted => MovedNote(
      FcIcon.unlock,
      nameOf(Named.provider, text('name')),
      words.welcomeNoteOffAddress,
      settings: [AccountSpot(text('name'))],
    ),
    MigrationNoticeKind.modelUnknown => MovedNote(
      FcIcon.model,
      values.containsKey('agent')
          ? words.welcomeNoteModel(agent())
          : words.welcomeNoteModelAll,
      words.welcomeNoteModelAbout,
      settings: const [AccountsSpot()],
    ),
    MigrationNoticeKind.gatewayStaysOpen => MovedNote(
      FcIcon.connection,
      values['again'] == true
          ? words.welcomeNoteReachAgain
          : words.welcomeNoteReach,
      values['again'] == true
          ? words.welcomeNoteReachAgainAbout
          : words.welcomeNoteReachAbout,
      settings: const [ThisPhoneSpot()],
    ),
    MigrationNoticeKind.gatewayKeyIsShort => MovedNote(
      FcIcon.key,
      words.welcomeNoteGatewayKey,
      words.welcomeNoteGatewayKeyAbout,
      settings: const [ThisPhoneSpot()],
    ),
    MigrationNoticeKind.searchServiceUnsupported => MovedNote(
      FcIcon.web,
      words.welcomeNoteSearch,
      words.welcomeNoteSearchAbout(nameOf(Named.provider, text('service'))),
      settings: const [WebSearchSpot()],
    ),
    // The tool is gone, so it stays off. Nobody has to do or know anything.
    MigrationNoticeKind.toolRuleDropped => null,
    MigrationNoticeKind.actionCenterKept => MovedNote(
      FcIcon.files,
      words.welcomeNoteActions,
      words.welcomeNoteActionsAbout(sum('count'), text('file'), agent()),
    ),
    MigrationNoticeKind.pluginsLeftOut => MovedNote(
      FcIcon.skill,
      words.welcomeNotePlugins,
      words.welcomeNotePluginsAbout,
    ),
  };
}

/// The Linux of version 1 cannot be used, and only its files move.
MovedNote? linuxNote(
  Words words, {
  required bool isOldThere,
  required LinuxState linux,
}) => !isOldThere || linux is! LinuxMissing
    ? null
    : MovedNote(
        FcIcon.terminal,
        words.welcomeNoteAppleLinux,
        words.welcomeNoteAppleLinuxAbout,
        settings: const [LinuxSpot()],
      );
