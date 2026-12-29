import 'package:fc_core/fc_core.dart';

import '../api/session.dart';
import '../services/agents/local_agents.dart';
import 'agent_import.dart';
import 'channel_import.dart';
import 'chat_address.dart';
import 'chats_import.dart';
import 'home_builder.dart';
import 'leftover_import.dart';
import 'legacy_chats.dart';
import 'legacy_config.dart';
import 'legacy_files.dart';
import 'lived_home.dart';
import 'messenger_chats.dart';
import 'migration_journal.dart';
import 'migration_progress.dart';
import 'new_home.dart';
import 'provider_import.dart';
import 'routine_import.dart';
import 'routine_permissions.dart';
import 'secret_transfer.dart';
import 'settings_import.dart';
import 'transcript_import.dart';
import 'whatsapp_import.dart';

/// What this version makes of version 1, in a [home] of its own beside the one
/// that 2.0.0 has made. Pieces of it are then taken over.
///
/// Conversations, media, documents, memory and skills are not in it. 2.0.0 had
/// brought all of them over, only some differently: see `RestOfChats`,
/// `RestOfDocuments` and `RestOfMemory`.
final class RestTrial {
  RestTrial._({
    required this.files,
    required this.config,
    required this.agents,
    required this.home,
    required this.secrets,
    required this.journal,
    required this.providers,
    required this.settings,
    required this.channels,
    required this.routines,
    required this.webTasks,
    required this.modelsOfChats,
    required this.numbers,
    required this.now,
  });

  static Future<RestTrial> run({
    required LegacyFiles files,
    required LegacyFiles? whatsAppLink,
    required LivedHome lived,
    required NewHome home,
    required SecretTransfer secrets,
    required MigrationJournal journal,
    required Pace pace,
    required DateTime now,
  }) async {
    final config = _withLeftOutLast(HomeBuilder.readConfig(files, journal));
    final agents = AgentImport.plan(config, files, as200: true);
    final numbers = numbersOfVersion1(whatsAppLink);
    final found = await LegacyChats.find(files, pace);
    final chats = _OldChats(files, found, lived, agents, numbers);

    final providers = ProviderImport(config, secrets, journal);
    await providers.run(files);
    providers.store(home);
    final settings = SettingsImport(config, secrets, journal, home);
    await settings.run();
    final channels = ChannelImport(
      config,
      files,
      secrets,
      journal,
      home,
      chats: chats.messengers,
      whatsAppLink: whatsAppLink,
    );
    await channels.run();
    final routines = RoutineImport(
      files,
      home,
      journal,
      now,
      permissions: RoutinePermissions(
        turnedOff: config.section('tools').strings('disabled').toSet(),
        services: RoutinePermissions.servicesIn(
          settings.settings.object('mcp_servers'),
        ),
      ),
    );
    // Where results go depends on what the user has done since.
    await routines.run(
      agents,
      heartbeat: config.section('heartbeat'),
      sessionOfRoutine: chats.ofRoutines,
      deliver: null,
    );
    await LeftoverImport(
      files: files,
      home: home,
      journal: journal,
    ).run(agents);
    return RestTrial._(
      files: files,
      config: config,
      agents: agents,
      home: home,
      secrets: secrets,
      journal: journal,
      providers: providers,
      settings: settings,
      channels: channels,
      routines: routines,
      webTasks: chats.webTasks,
      modelsOfChats: chats.models,
      numbers: numbers,
      now: now,
    );
  }

  final LegacyFiles files;
  final LegacyConfig config;

  /// With the ids that 2.0.0 gave them, and all else as it is now.
  final List<PlannedAgent> agents;
  final NewHome home;
  final SecretTransfer secrets;
  final MigrationJournal journal;
  final ProviderImport providers;
  final SettingsImport settings;
  final ChannelImport channels;
  final RoutineImport routines;

  /// The conversation of each name under which programs start tasks, by its key
  /// in `state.db`.
  final Map<String, String> webTasks;

  /// What version 1 called the model of each conversation that had one of its own,
  /// by its id in `state.db`.
  final Map<String, String> modelsOfChats;

  /// See `numbersOfVersion1`.
  final Map<String, String> numbers;

  /// When it was made.
  final DateTime now;

  /// Whether 2.0.0 left the MCP server [server] of version 1 out: it ran no
  /// programs, and refused an address with an @ anywhere in it.
  static bool isLeftOut(JsonMap server) =>
      server.str('transport_type') == 'stdio' ||
      '${Uri.tryParse(server.text('base_url') ?? server.text('url') ?? '')}'
          .contains('@');

  /// The servers that 2.0.0 did not leave out have the names they get without
  /// the others.
  static LegacyConfig _withLeftOutLast(LegacyConfig config) {
    final servers = config.json.objects('mcp_servers');
    return servers.any(isLeftOut)
        ? LegacyConfig.of({
            ...config.json,
            'mcp_servers': [
              ...servers.where((server) => !isLeftOut(server)),
              ...servers.where(isLeftOut),
            ],
          })
        : config;
  }
}

/// The conversations of version 1 that are still in the home, without reading
/// them again.
final class _OldChats {
  _OldChats(
    LegacyFiles files,
    LegacyChats found,
    LivedHome home,
    List<PlannedAgent> agents,
    Map<String, String> numbers,
  ) {
    final kept = keptChats(home);
    final book = ChatAddressBook(
      agents: {for (final agent in agents.reversed) agent.legacy.id: agent.id},
      activeAgent: LocalAgents.firstId,
      numbers: numbers,
    );
    for (final chat in found.all) {
      final it = kept[TranscriptImport.endOfId(chat.id)];
      if (it == null) {
        // The user has deleted it since, or there was never anything in it.
        final address = switch (chat.keyIn(files)) {
          final key? => book.find(key),
          null => null,
        };
        if (address?.chatId case final id? when address!.chatType == 'direct') {
          messengers.addGone(channel: address.source, chatId: id);
        }
        continue;
      }
      if (chat.entry?.model case final model?) models[it.id] = model;
      if (numbers[it.chatId] ?? it.chatId case final id?) {
        messengers.add(
          channel: it.source,
          chatId: id,
          isGroup: it.chatType == 'group',
          isInUse: chat.entry != null || !found.hasList,
          usedAt: it.usedAt,
        );
      }
      if (chat.entry?.key ?? chat.keyIn(files) case final key?
          when ChatsImport.isOfRoutine(key)) {
        ofRoutines[key] = it.id;
      }
      // Version 1 went on with those that were still on its list.
      final key = chat.entry?.key;
      if (key != null &&
          it.source == SessionSource.api &&
          book.find(key).source == SessionSource.api) {
        webTasks['app.api.alias.\n${it.agentId}\n$key'] = it.id;
      }
    }
  }

  final MessengerChats messengers = MessengerChats();
  final Map<String, String> webTasks = {};
  final Map<String, String> models = {};

  /// See [ChatsImport.sessionOfRoutine].
  final Map<String, String> ofRoutines = {};
}
