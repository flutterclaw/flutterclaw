import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:path/path.dart' as p;

import '../api/session.dart';
import '../services/shared/atomic_file.dart';
import '../services/shared/text.dart';
import 'agent_import.dart';
import 'legacy_config.dart';
import 'legacy_files.dart';
import 'migration_journal.dart';
import 'migration_report.dart';
import 'new_home.dart';
import 'secret_transfer.dart';

/// Looks for what version 1 had and version 2 does not take over, so that the
/// user is told of what they had and nothing is missed without a word.
final class LeftoverImport {
  LeftoverImport({
    required this._files,
    required this._home,
    required this._secrets,
    required this._journal,
  });

  static const String actionCenterFile = 'action-center.md';

  /// Longest file about the action center.
  static const int _maxText = 200000;

  final LegacyFiles _files;
  final NewHome _home;
  final SecretTransfer _secrets;
  final MigrationJournal _journal;

  /// [chatSources] says where the conversations that were brought over are
  /// from.
  Future<void> run(
    List<PlannedAgent> agents, {
    required LegacyConfig config,
    required Set<String> chatSources,
  }) async {
    for (final agent in agents) {
      final workspace = agent.legacy.workspace;
      await _journal.guard(
        '$workspace/action_center/items.json',
        () => _actionCenter(agent),
      );
    }
    if (agents.any(
      (agent) => _files.list('${agent.legacy.workspace}/plugins').isNotEmpty,
    )) {
      _journal.note(MigrationNoticeKind.pluginsLeftOut);
    }
    if (_files.list('browser_profiles').isNotEmpty) {
      _journal.note(MigrationNoticeKind.browserSignInsLeftOut);
    }
    if (await _secrets.read('api_key_clawhub') != null) {
      _journal.note(MigrationNoticeKind.clawHubSignInLeftOut);
    }
    // Only a call of the web address made such a conversation.
    if (chatSources.contains(SessionSource.api)) {
      _journal.note(MigrationNoticeKind.webhookLeftOut);
    }
    // Version 1 knew people by their number, version 2 does by an id.
    if (chatSources.contains('signal')) {
      _journal.note(MigrationNoticeKind.signalStartsAnew);
    }
    for (final server in config.json.objects('mcp_servers')) {
      if (server.str('transport_type') != 'sse') continue;
      _journal.note(MigrationNoticeKind.mcpServerOldTransport, {
        'server': server.text('name') ?? 'server',
      });
    }
  }

  /// What the agent had put aside for the user and was not dismissed goes into
  /// a file in its workspace.
  void _actionCenter(PlannedAgent agent) {
    final path = '${agent.legacy.workspace}/action_center/items.json';
    if (!_files.isFile(path)) return;
    final file = _files.readJson(path);
    if (file.value == null) {
      _journal.unreadable(path);
      return;
    }
    final items = [
      for (final item in objectsIn(file.value))
        if (item.str('status') != 'dismissed') item,
    ];
    if (items.isEmpty) return;
    final text = StringBuffer(
      '# Action center of version 1\n\nWhat was put aside for you and not '
      'dismissed, the newest first.\n',
    );
    for (final item in items) {
      final at = legacyTime(item['created_at']);
      final title = oneLine(item.text('title') ?? '');
      text.write('\n## $title\n');
      final day = at?.toIso8601String().split('T').first;
      if (day != null) text.write('\n$day\n');
      if (item.text('body') case final body?) text.write('\n${body.trim()}\n');
    }
    final workspace = p.join(_home.agentHome(agent.id), 'workspace');
    var name = actionCenterFile;
    if (File(p.join(workspace, name)).existsSync()) {
      name = 'action-center-version-1.md';
    }
    Directory(workspace).createSync(recursive: true);
    writeTextAtomically(p.join(workspace, name), shorten('$text', _maxText));
    _journal.note(MigrationNoticeKind.actionCenterKept, {
      'agent': agent.id,
      'count': items.length,
      'file': name,
    });
  }
}
