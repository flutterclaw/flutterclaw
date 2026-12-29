import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support.dart';

void main() {
  const items = 'workspace/action_center/items.json';

  Set<MigrationNoticeKind> kindsOf(MigrationReport report) => {
    for (final notice in report.notices) notice.kind,
  };

  const leftovers = {
    MigrationNoticeKind.actionCenterKept,
    MigrationNoticeKind.pluginsLeftOut,
  };

  test('what stays behind is named to who had it', () async {
    final phone = UpdatedPhone();
    final legacy = phone.legacy;
    legacy.config({});
    legacy.writeJson(items, [
      {
        'id': '2',
        'title': 'Backup\n## failed',
        'body': 'The disk is full.',
        'status': 'unread',
        'created_at': '2026-06-02T08:00:00',
      },
      {'id': '1', 'title': 'Old', 'status': 'dismissed'},
    ]);
    legacy.write('workspace/plugins/weather/plugin.json', '{}');

    final runtime = await phone.update();
    final report = readMigrationReport(phone.home)!;
    expect(kindsOf(report), containsAll(leftovers));
    expect(
      noticesOf(report, MigrationNoticeKind.actionCenterKept).single.values,
      {'agent': 'default', 'count': 1, 'file': 'action-center.md'},
    );
    final kept = File(
      p.join(runtime.agents.defaultAgent.workspace, 'action-center.md'),
    ).readAsStringSync();
    expect(kept, contains('## Backup ## failed\n\n2026-06-02\n'));
    expect(kept, contains('The disk is full.'));
    expect(kept, isNot(contains('Old')));
  });

  test('a report of 2.0.0 with a kind that is gone can be read', () async {
    final phone = UpdatedPhone();
    phone.legacy
      ..config({})
      ..write('workspace/plugins/weather/plugin.json', '{}');
    await phone.update();
    final file = File(p.join(phone.home, 'migration.json'));
    final json = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    (json['notices']! as List).insert(0, {
      'kind': 'browserSignInsLeftOut',
      'values': <String, Object?>{},
    });
    file.writeAsStringSync(jsonEncode(json));
    expect(kindsOf(readMigrationReport(phone.home)!), {
      MigrationNoticeKind.pluginsLeftOut,
    });
  });

  test('who was signed in to ClawHub still is', () async {
    final phone = UpdatedPhone();
    phone.legacy.config({});
    phone.legacy.keychain['api_key_clawhub'] = 'clawhub-test-value';
    final runtime = await phone.update();
    expect(await runtime.skills.isSignedInToHub(), isTrue);
    expect(
      phone.host.secrets.values,
      containsPair('skills_hub_token', 'clawhub-test-value'),
    );
    expect(phone.newFiles, isNot(contains('clawhub-test-value')));
  });

  test('a file of the user is not written over', () async {
    final phone = UpdatedPhone();
    phone.legacy.config({});
    phone.legacy.write('workspace/action-center.md', 'Mine');
    phone.legacy.writeJson(items, [
      {'title': 'New', 'status': 'read'},
    ]);
    final runtime = await phone.update();
    final workspace = runtime.agents.defaultAgent.workspace;
    expect(
      File(p.join(workspace, 'action-center.md')).readAsStringSync(),
      'Mine',
    );
    expect(
      File(p.join(workspace, 'action-center-version-1.md')).readAsStringSync(),
      contains('## New'),
    );
  });

  test('a report with a kind that is gone tells the others', () async {
    final phone = UpdatedPhone();
    phone.legacy.config({});
    phone.legacy.write('workspace/plugins/weather/plugin.json', '{}');
    await phone.migrate();
    final file = File(p.join(phone.home, 'migration.json'));
    final json = jsonDecode(file.readAsStringSync()) as JsonMap;
    file.writeAsStringSync(
      jsonEncode({
        ...json,
        'notices': [
          // An earlier version did not go on with these chats.
          {'kind': 'signalStartsAnew', 'values': <String, Object?>{}},
          ...json.objects('notices'),
        ],
      }),
    );

    final report = readMigrationReport(phone.home)!;
    expect(kindsOf(report), {MigrationNoticeKind.pluginsLeftOut});
    expect(isRestMissing(phone.home), isFalse);
    expect((await phone.open()).agents.all, isNotEmpty);
  });

  test('who had none of it hears nothing', () async {
    final phone = UpdatedPhone();
    phone.legacy.config({});
    phone.legacy.writeJson(items, [
      {'title': 'Old', 'status': 'dismissed'},
    ]);
    phone.legacy.transcript('telegram:5').user('Hi');
    await phone.update();
    expect(
      kindsOf(readMigrationReport(phone.home)!).intersection(leftovers),
      isEmpty,
    );
  });
}
