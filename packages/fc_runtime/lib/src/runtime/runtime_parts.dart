import 'dart:async';

import 'package:fc_llm/fc_llm.dart';
import 'package:fc_mail/fc_mail.dart' show MailNetwork;
import 'package:logging/logging.dart';

import '../attachments/attachment_shelf.dart';
import '../engine/call/local_calls.dart';
import '../engine/interactions.dart';
import '../engine/prompts.dart';
import '../engine/sessions.dart';
import '../engine/subagents.dart';
import '../kernel/kernel.dart';
import '../mcp/mcp.dart';
import '../services/agents/local_agents.dart';
import '../services/commands/local_commands.dart';
import '../services/config/local_config.dart';
import '../services/cron/local_cron.dart';
import '../services/delivery/local_deliveries.dart';
import '../services/files/local_data.dart';
import '../services/files/local_files.dart';
import '../services/files/local_storage.dart';
import '../services/files/local_usage.dart';
import '../services/mail/local_mail.dart';
import '../services/media/local_media.dart';
import '../services/memory/local_memory.dart';
import '../services/models/local_models.dart';
import '../services/prompt/local_prompt_sources.dart';
import '../services/skills/local_skills.dart';
import '../tools/registry.dart';
import 'host_environment.dart';
import 'housekeeping.dart';

final Logger _log = Logger('fc.runtime');

/// Creates the parts of the runtime, starts them in the right order and stops
/// them in the reverse one.
final class RuntimeParts {
  /// Constructors only read files, so nothing runs yet. The order matters for
  /// the first four: agents read settings, and the model client needs to know
  /// where providers and credentials come from.
  RuntimeParts(
    this._kernel, {
    required LlmBackendFactory llm,
    required MailNetwork mail,
  }) {
    final kernel = _kernel;
    kernel
      ..config = LocalConfig(kernel)
      ..agents = _agents = LocalAgents(kernel)
      ..models = _models = LocalModels(kernel)
      ..llm = llm(
        providers: _models,
        credentials: _models,
        environment: HostEnvironment(kernel.host),
      )
      ..storage = LocalStorage(kernel)
      ..media = _media = LocalMedia(kernel)
      ..files = _files = LocalFiles(kernel)
      ..usage = LocalUsage(kernel)
      ..memory = LocalMemory(kernel)
      ..skills = _skills = LocalSkills(kernel)
      ..promptSources = LocalPromptSources(kernel)
      ..commands = LocalCommands(kernel)
      ..sessions = LocalSessions(kernel)
      ..prompts = _prompts = LocalPrompts(kernel)
      ..calls = _calls = LocalCalls(kernel)
      ..subagents = LocalSubagents(kernel)
      ..interactions = _interactions = LocalInteractions(kernel)
      ..gate = _interactions
      ..mcp = _mcp = LocalMcp(kernel)
      ..mail = _mail = LocalMail(kernel, network: mail)
      ..tools = _tools = LocalTools(kernel)
      ..toolBox = _tools
      ..deliveries = _deliveries = LocalDeliveries(kernel)
      ..cron = _cron = LocalCron(kernel);
    data = LocalData(kernel);
    _housekeeping = Housekeeping(kernel, {
      'database': () => kernel.store.prune(kernel.now),
      'tool results': _tools.cleanUp,
      'deleted agents': _agents.purgeTrash,
      'deleted skills': _skills.purgeTrash,
      'deleted files': _files.purgeTrash,
      'unused media': _media.removeUnused,
      'copies of attachments': AttachmentShelf(kernel).cleanUp,
      'model catalog': _models.refreshCatalog,
      'write-ahead log': kernel.store.checkpoint,
    });
  }

  final Kernel _kernel;
  late final LocalData data;
  late final LocalAgents _agents;
  late final LocalModels _models;
  late final LocalMedia _media;
  late final LocalFiles _files;
  late final LocalSkills _skills;
  late final LocalPrompts _prompts;
  late final LocalCalls _calls;
  late final LocalInteractions _interactions;
  late final LocalMcp _mcp;
  late final LocalMail _mail;
  late final LocalTools _tools;
  late final LocalDeliveries _deliveries;
  late final LocalCron _cron;
  late final Housekeeping _housekeeping;
  Future<void>? _accounts;

  /// Takes up what the last process left behind and goes on from there.
  void start() {
    _tools.start();
    _mcp.start();
    // First the turns: subagents, routines and deliveries look at what became
    // of them.
    _prompts.start();
    _deliveries.start();
    _cron.start();
    _kernel.store.settleCopy();
    _housekeeping.start();
    // The keychain can be slow, or locked. Only the list of accounts after the
    // loss of the database depends on it.
    _accounts = _models.refreshAccounts();
    unawaited(_models.learnServers());
  }

  /// Lets the running turns finish for up to [grace] and stops everything.
  /// A part that fails to stop does not keep the others from it.
  Future<void> stop(Duration grace) async {
    await _attempt('housekeeping', _housekeeping.close);
    await _attempt('calls', _calls.close);
    await _attempt('prompts', () => _prompts.stop(grace));
    await _attempt('cron', _cron.stop);
    await _attempt('deliveries', _deliveries.stop);
    await _attempt('tools', _tools.close);
    await _attempt('mcp', _mcp.stop);
    await _attempt('mail', () async => _mail.stop());
    await _attempt('data', data.stop);
    await _attempt('accounts', () async => _accounts);
    await _attempt('models', _models.close);
    await _attempt('model client', () async => _kernel.llm.close());
  }

  static Future<void> _attempt(
    String name,
    Future<void> Function() body,
  ) async {
    try {
      await body();
    } on Object catch (error, stack) {
      _log.severe('The part "$name" did not stop properly', error, stack);
    }
  }
}
