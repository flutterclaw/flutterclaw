/// Data as version 1 of the app has left it on a phone:
///
///     dart run test/devices/old_home.dart <directory> <address of the model>
///
/// The directory is the one with the documents of the app. `moving.journey` opens
/// the app with it.
library;

import 'dart:io';

import '../../packages/fc_runtime/test/migration/legacy_home.dart';

const _luna = '6f1d2c3b-aaaa-4bbb-8ccc-000000000001';

void main(List<String> arguments) {
  final [directory, model] = arguments;
  writeOldHome(Directory(directory), model: model);
}

/// An agent with a chat, a memory, a routine for Mondays and a messenger, whose
/// account is a [model] at a computer of the user.
void writeOldHome(Directory documents, {required String model}) {
  final started = legacyIso(DateTime.utc(2026, 3, 1));
  final home = LegacyHome.at(Directory('${documents.path}/flutterclaw'))
    ..config({
      'agents': {
        'defaults': {'workspace': 'workspace', 'model_name': 'Home'},
      },
      'model_list': [
        {
          'model_name': 'Home',
          'model': 'test-model',
          'provider': 'custom',
          'api_base': model,
          'api_key': 'test-key',
          'is_free': true,
        },
      ],
      'channels': {
        'signal': {
          'enabled': true,
          // Nothing answers there.
          'api_url': 'http://192.168.1.5:8080',
          'account': '+15550100',
          'allow_from': ['+15550101', '+15550102'],
        },
      },
      // It ran all the time unless somebody turned that off.
      'gateway': {'host': '127.0.0.1', 'auto_start': true},
      'onboarding_completed': true,
      'agent_profiles': [
        {
          'id': _luna,
          'name': 'Luna',
          'emoji': '🌙',
          'workspace_path': 'agents/$_luna',
          'model_name': 'Home',
          'created_at': started,
          'last_used_at': started,
          'is_default': true,
        },
      ],
      'active_agent_id': _luna,
    })
    ..write(
      'agents/$_luna/IDENTITY.md',
      '# Identity\n\nName: **Luna**\nEmoji: 🌙\n',
    )
    ..write(
      'agents/$_luna/memory/MEMORY.md',
      '# Memory\n\n- The garden is behind the house\n',
    )
    ..writeJson('agents/$_luna/cron/jobs.json', [
      {
        'id': 'job-1',
        'name': 'Water the roses',
        'task': 'Remind me to water the roses',
        'cron_expression': '0 9 * * 1',
        'repeat': true,
        'enabled': true,
        'created_at': started,
        'run_count': 12,
      },
    ]);
  const key = 'webchat:$_luna';
  final chat = home.transcript(key, at: DateTime.utc(2026, 12, 1))
    ..user('Plan my garden')
    ..assistant('With **roses**?');
  home.index([chat.entry(key, title: 'Garden plan')]);
}
