import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart' show ModelRef;
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../api/host.dart';
import '../services/agents/local_agents.dart';
import '../services/config/config_schema.dart';
import '../services/config/schema_check.dart';
import '../services/shared/atomic_file.dart';
import '../services/shared/old_texts.dart';
import 'agent_import.dart';
import 'channel_import.dart';
import 'chat_address.dart';
import 'chats_import.dart';
import 'file_copy.dart';
import 'leftover_import.dart';
import 'legacy_chats.dart';
import 'legacy_config.dart';
import 'legacy_files.dart';
import 'media_writer.dart';
import 'memory_import.dart';
import 'migration_failure.dart';
import 'migration_journal.dart';
import 'migration_progress.dart';
import 'migration_report.dart';
import 'new_home.dart';
import 'provider_import.dart';
import 'results_chat.dart';
import 'results_later.dart';
import 'routine_import.dart';
import 'routine_permissions.dart';
import 'secret_transfer.dart';
import 'settings_import.dart';
import 'skill_import.dart';
import 'transcript_import.dart';
import 'transcript_reader.dart';
import 'whatsapp_import.dart';

final Logger _log = Logger('fc.migration');

/// Fills a [NewHome] from the data of version 1, one part after the other.
final class HomeBuilder {
  HomeBuilder({
    required this._files,
    required this._home,
    required this._secrets,
    required this._journal,
    required this._pace,
    required this._now,
    this._whatsAppLink,
  });

  final LegacyFiles _files;
  final NewHome _home;
  final SecretTransfer _secrets;
  final MigrationJournal _journal;
  final Pace _pace;
  final DateTime _now;
  final LegacyFiles? _whatsAppLink;

  /// Builds everything, stores the secrets in [store] and closes the home.
  Future<MigrationReport> build(SecretStore store) async {
    try {
      final counts = await _fill();
      _pace.report(MigrationStep.finishing, 0.95);
      await _secrets.storeIn(store);
      final report = MigrationReport(
        finishedAt: _now,
        counts: counts,
        notices: _journal.notices,
      );
      writeMigrationReport(_home.path, report);
      await _home.close();
      return report;
    } on Object {
      _home.abandon();
      rethrow;
    }
  }

  Future<MigrationCounts> _fill() async {
    await _pace.breathe();
    _pace.report(MigrationStep.settings, 0.01);
    final config = readConfig(_files, _journal);
    final agents = AgentImport.plan(config, _files);
    await _pace.breathe();
    final providers = ProviderImport(config, _secrets, _journal);
    await providers.run(_files);
    final settings = SettingsImport(config, _secrets, _journal, _home);
    await settings.run();
    await _pace.breathe();

    final copy = FileCopy(_files, _pace);
    final memory = MemoryImport(_files, _journal, _now);
    final skills = SkillImport(_files, copy, _journal);
    final importer = AgentImport(
      files: _files,
      home: _home,
      copy: copy,
      memory: memory,
      skills: skills,
      journal: _journal,
      now: _now,
    );
    final shared = switch (defaultOf(config)) {
      final name? => providers.refOf(name),
      null => null,
    };
    for (final (index, agent) in agents.indexed) {
      _pace.report(MigrationStep.agents, 0.03 + 0.12 * index / agents.length);
      // Without any model the name is only what version 1 began with.
      final name = agent.legacy.model;
      final model = name == null ? null : providers.refOf(name);
      if (name != null && model == null && config.models.isNotEmpty) {
        _journal.note(MigrationNoticeKind.modelUnknown, {'agent': agent.id});
      }
      await importer.run(
        agent,
        hue: index,
        // Version 1 wrote one into every agent, and changed it in all of them
        // together. An agent that has none follows the default.
        model: model == shared ? null : model,
        // The list for everybody has all but the default model.
        fallbacks: model == null || model == shared
            ? null
            : providers.othersThan(model),
      );
      await _pace.breathe();
    }
    OldTexts(_home.meta).add(facts: memory.facts, guides: importer.guides);

    final media = MediaWriter(_home.path, _pace);
    final reader = TranscriptReader(_files, _pace);
    final chats = ChatsImport(
      _home,
      reader,
      TranscriptImport(
        home: _home,
        reader: reader,
        media: media,
        addresses: ChatAddressBook(
          // Of two with the same id, version 1 found the first.
          agents: {
            for (final agent in agents.reversed) agent.legacy.id: agent.id,
          },
          activeAgent: LocalAgents.firstId,
          numbers: numbersOfVersion1(_whatsAppLink),
        ),
        modelOf: providers.refOf,
        now: _now,
        pace: _pace,
      ),
      _journal,
      _pace,
    );
    final found = await LegacyChats.find(_files, _pace);
    if (found.isListDamaged) {
      _journal.unreadable('${LegacyChats.directory}/sessions.json');
    }
    await chats.run(found, from: 0.15, to: 0.92);
    media.close();
    await _pace.breathe();

    final channels = ChannelImport(
      config,
      _files,
      _secrets,
      _journal,
      _home,
      chats: chats.messengers,
      whatsAppLink: _whatsAppLink,
    );
    await channels.run();
    final routines = RoutineImport(
      _files,
      _home,
      _journal,
      _now,
      permissions: RoutinePermissions(
        turnedOff: config.section('tools').strings('disabled').toSet(),
        services: RoutinePermissions.servicesIn(
          settings.settings.object('mcp_servers'),
        ),
      ),
    );
    final results = chatForResults(
      channels.resultsWentTo,
      channels: channels.settings,
      isWith: (_, _) => false,
      isOnlyByProgram: channels.chats.isOnlyByProgram,
    );
    await routines.run(
      agents,
      heartbeat: config.section('heartbeat'),
      sessionOfRoutine: chats.sessionOfRoutine,
      deliver: results,
    );
    if (results == null) {
      _home.meta.write(
        ResultsLater.key,
        ResultsLater.textOf(channels.resultsWentTo, routines.withResults),
      );
    }
    await _pace.breathe();
    providers.store(_home);
    _writeConfig(config, providers, settings, channels, memory);
    await LeftoverImport(
      files: _files,
      home: _home,
      journal: _journal,
    ).run(agents);

    _pace.report(MigrationStep.checking, 0.93);
    final counts = MigrationCounts(
      agents: agents.length,
      chats: chats.chats,
      messages: chats.messages,
      attachments: media.count,
      providers: providers.count,
      channels: channels.count,
      routines: routines.count,
      skills: skills.count,
      memories: memory.facts.length,
      mcpServers: settings.mcpServers,
    );
    await _pace.breathe();
    _check(counts, chats);
    await _pace.breathe();
    return counts;
  }

  /// The settings, from their copy when they are damaged. Without either, the
  /// agents are those that have a directory.
  static LegacyConfig readConfig(LegacyFiles files, MigrationJournal journal) {
    final file = files.readJson('config.json');
    final json = asJsonMap(file.value);
    if (json != null) {
      if (file.isDamaged) {
        journal.note(MigrationNoticeKind.settingsDamaged, {'recovered': true});
      }
      return LegacyConfig.of(json);
    }
    journal.note(MigrationNoticeKind.settingsDamaged, {'recovered': false});
    final config = LegacyConfig.of(const {});
    final agents = AgentImport.found(files);
    return agents.isEmpty ? config : config.withAgents(agents);
  }

  /// The name of the model that answers for everybody.
  static String? defaultOf(LegacyConfig legacy) =>
      legacy.defaultModel ?? legacy.activeAgent.model;

  void _writeConfig(
    LegacyConfig legacy,
    ProviderImport providers,
    SettingsImport settings,
    ChannelImport channels,
    MemoryImport memory,
  ) {
    final name = defaultOf(legacy);
    final model = name == null ? null : providers.refOf(name);
    if (name != null && model == null && legacy.models.isNotEmpty) {
      _journal.note(MigrationNoticeKind.modelUnknown);
    }
    final config = <String, Object?>{
      'agent': {'default': LocalAgents.firstId},
      if (model != null)
        'model': {
          'default': '$model',
          'fallbacks': ?_names(providers.othersThan(model)),
        },
      'providers': providers.settings,
      ...settings.settings,
      if (memory.limits case final limits when limits.isNotEmpty)
        'memory': {...?settings.settings.object('memory'), ...limits},
      if (channels.settings.isNotEmpty) 'channels': channels.settings,
    };
    for (final issue in checkSchema(configSchema, config)) {
      // The importers only write what is allowed. Should one of them be wrong,
      // the runtime must not find settings it cannot understand.
      _log.severe('A setting was left out: ${issue.dottedPath}');
      _remove(config, issue.path);
    }
    writeJsonAtomically(p.join(_home.path, 'config.json'), config);
  }

  static List<String>? _names(List<ModelRef>? models) =>
      models == null ? null : [for (final model in models) '$model'];

  static void _remove(JsonMap config, List<String> path) {
    Object? at = config;
    for (final part in path.take(path.length - 1)) {
      at = at is Map<String, Object?> ? at[part] : null;
    }
    if (at is Map<String, Object?>) at.remove(path.last);
  }

  /// What was counted while reading must be what is stored now.
  void _check(MigrationCounts counts, ChatsImport chats) {
    int stored(String table) =>
        _home.db.select('SELECT count(*) FROM $table').first.columnAt(0) as int;
    if (stored('sessions') < chats.chats ||
        stored('messages') < chats.messages ||
        stored('cron_jobs') != counts.routines) {
      _log.severe('The copy is not complete.');
      throw const MigrationPostponed(MigrationObstacle.storageUnavailable);
    }
  }
}
