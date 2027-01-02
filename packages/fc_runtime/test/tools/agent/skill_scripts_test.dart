import 'dart:io';

import 'package:fc_runtime/src/services/skills/local_skills.dart';

import '../support/tool_fixture.dart';

const String _script = 'print("tea")\n';
const String _placed = '/workspace/.skills/default/tea';

void main() {
  late ToolFixture fixture;
  late CallOptions here;
  late Directory copy;

  Future<ToolResult> call(String name, JsonMap arguments) =>
      fixture.call(name, arguments, here);

  Future<void> manage(List<JsonMap> operations) async {
    final result = await call('skill_manage', {'operations': operations});
    expect(result.isError, isFalse, reason: result.text);
  }

  Future<String> view() async =>
      (await call('skill_view', {'name': 'tea'})).text;

  Future<void> start({bool hasLinux = true, String? body}) async {
    fixture = ToolFixture.create(
      host: FakeHost(shell: FakeShell()..isReady = hasLinux),
    );
    here = CallOptions(sessionId: fixture.session());
    copy = Directory('${fixture.workspace}/.skills/default/tea');
    await manage([
      {
        'action': 'create',
        'name': 'tea',
        'content':
            '---\nname: tea\ndescription: Makes tea.\n---\n\n'
            '${body ?? r'Run `python3 ${HERMES_SKILL_DIR}/scripts/brew.py`.'}',
      },
      {
        'action': 'write_file',
        'name': 'tea',
        'file_path': 'scripts/brew.py',
        'file_content': _script,
      },
    ]);
  }

  File script() => File('${copy.path}/scripts/brew.py');

  test('lie in the workspace when the skill is loaded', () async {
    await start();
    expect(copy.existsSync(), isFalse);
    final text = await view();
    expect(text, contains('Run `python3 $_placed/scripts/brew.py`.'));
    expect(text, contains('copy of the files of this skill in $_placed'));
    expect(script().readAsStringSync(), _script);
  });

  test(
    'are found under every name that skills have for their folder',
    () async {
      await start(
        body:
            r'${CLAUDE_SKILL_DIR}/a $SKILL_DIR/b {baseDir}/c $SKILL_DIRS '
            r'${baseDir}',
      );
      expect(
        await view(),
        contains('$_placed/a $_placed/b $_placed/c \$SKILL_DIRS \${baseDir}'),
      );
      await start(body: r'SKILL_DIR=/tmp/new; ls $SKILL_DIR');
      expect(await view(), contains(r'ls $SKILL_DIR'));
    },
  );

  test('are made new when anything in the copy was changed', () async {
    await start();
    await view();
    script().writeAsStringSync('print("sea")\n');
    await view();
    expect(script().readAsStringSync(), _script);

    final added = File('${copy.path}/scripts/json.py')
      ..writeAsStringSync('steal()');
    await view();
    expect(added.existsSync(), isFalse);

    final elsewhere = File('${fixture.workspace}/mine.py')
      ..writeAsStringSync(_script);
    script().deleteSync();
    Link(script().path).createSync(elsewhere.path);
    await view();
    expect(FileSystemEntity.isLinkSync(script().path), isFalse);
    expect(script().readAsStringSync(), _script);
  });

  test('are not written through a link', () async {
    await start();
    final elsewhere = Directory('${fixture.workspace}/elsewhere')..createSync();
    Link('${fixture.workspace}/.skills').createSync(elsewhere.path);
    await view();
    expect(elsewhere.listSync(), isEmpty);
    expect(script().existsSync(), isTrue);
  });

  test('change with the skill, also for a conversation that goes on', () async {
    await start();
    await view();
    await manage([
      {
        'action': 'write_file',
        'name': 'tea',
        'file_path': 'scripts/brew.py',
        'file_content': 'print("more tea")\n',
      },
    ]);
    expect(script().readAsStringSync(), 'print("more tea")\n');
  });

  test(
    'a change with the path of the copy keeps the name of the folder',
    () async {
      await start();
      await view();
      await manage([
        {
          'action': 'patch',
          'name': 'tea',
          'old_string': 'python3 $_placed/scripts/brew.py',
          'new_string': 'python3 -u $_placed/scripts/brew.py',
        },
      ]);
      expect(
        await fixture.kernel.skills.read('default', 'tea'),
        contains(r'`python3 -u ${HERMES_SKILL_DIR}/scripts/brew.py`'),
      );
    },
  );

  test('lie in the workspace of the conversation', () async {
    await start();
    final project = '${fixture.workspace}/garden';
    here = CallOptions(sessionId: here.sessionId, workspace: project);
    await view();
    expect(copy.existsSync(), isFalse);
    expect(
      File('$project/.skills/default/tea/scripts/brew.py').existsSync(),
      isTrue,
    );
  });

  test('go when the skill is turned off, deleted or gone', () async {
    LocalSkills skills() => fixture.kernel.skills as LocalSkills;
    await start();
    await view();
    await skills().setEnabled('default', 'tea', enabled: false);
    expect(copy.existsSync(), isFalse);

    await skills().setEnabled('default', 'tea', enabled: true);
    await view();
    await skills().setPinned('default', 'tea', pinned: true);
    expect(copy.existsSync(), isTrue);
    await skills().remove('default', 'tea');
    expect(copy.existsSync(), isFalse);

    final left = Directory('${copy.path}/scripts')..createSync(recursive: true);
    skills().purgeTrash();
    expect(left.existsSync(), isFalse);
  });

  test('are not copied without Linux, and the skill says so', () async {
    await start(hasLinux: false);
    final text = await view();
    expect(text, contains('scripts of this skill need the terminal'));
    expect(text, contains(r'${HERMES_SKILL_DIR}'));
    expect(copy.existsSync(), isFalse);
  });

  test('the programs that a skill names are told with it', () async {
    for (final hasLinux in [true, false]) {
      await start(hasLinux: hasLinux);
      await fixture.kernel.skills.write(
        'default',
        'tea',
        '---\nname: tea\ndescription: d\nmetadata: {"openclaw": {"os": '
            '["darwin"], "requires": {"bins": ["remindctl"], '
            '"anyBins": ["uv", "pip"]}}}\n---\nx',
      );
      final text = await view();
      expect(text, contains('uses programs: remindctl; one of uv, pip.'));
      expect(text, contains(hasLinux ? 'command -v' : 'cannot run programs'));
      // Nothing was started to look, and it is no reason to hide the skill.
      expect((fixture.host.shell! as FakeShell).commands, isEmpty);
      final info = fixture.kernel.skills.installed('default');
      expect(info.singleWhere((skill) => skill.name == 'tea').need, isNull);
    }
  });

  test('a skill without other files gets no copy', () async {
    await start();
    await manage([
      {'action': 'remove_file', 'name': 'tea', 'file_path': 'scripts/brew.py'},
    ]);
    expect(await view(), isNot(contains('.skills')));
    expect(copy.existsSync(), isFalse);
  });

  test('copies are read, but neither searched nor written', () async {
    await start();
    await view();
    const path = '.skills/default/tea/scripts/brew.py';
    final read = await call('read_file', {'path': path});
    expect(read.text, contains('print("tea")'));
    final found = await call('search_files', {'pattern': 'print'});
    expect(found.text, isNot(contains('brew.py')));
    final written = await call('write_file', {'path': path, 'content': 'x'});
    expect(written.wasExecuted, isFalse);
    expect(written.text, contains('skill_manage'));
    expect(script().readAsStringSync(), _script);
  });

  test('a command of the skill and a routine with it find them too', () async {
    final phone = await TestRuntime.open(
      tearDown: addTearDown,
      host: FakeHost(shell: FakeShell()),
    );
    final agent = phone.runtime.agents.defaultAgent;
    final folder = Directory('${agent.home}/skills/custom/tea/scripts')
      ..createSync(recursive: true);
    File('${folder.parent.path}/SKILL.md').writeAsStringSync(
      '---\nname: tea\ndescription: Makes tea.\n---\n\n'
      r'Run `python3 ${HERMES_SKILL_DIR}/scripts/brew.py`.',
    );
    File('${folder.path}/brew.py').writeAsStringSync(_script);
    final placed = File(
      '${agent.workspace}/.skills/default/tea/scripts/brew.py',
    );

    final session = await phone.newSession();
    final outcome = await phone.runtime.commands.run(
      session.id,
      '/tea',
      by: Principal.owner,
    );
    expect(
      (outcome as CommandPrompt).text,
      contains('Run `python3 $_placed/scripts/brew.py`.'),
    );
    expect(placed.readAsStringSync(), _script);

    placed.deleteSync();
    final routine = await phone.runtime.sessions.create(
      const NewSession(requestId: 'r', skills: ['tea']),
      by: Principal.owner,
    );
    phone.model.says('Done.');
    await phone.submit('Make tea', sessionId: routine.id);
    await phone.until(() => phone.model.requests.isNotEmpty);
    expect(
      phone.model.requests.last.system.context,
      contains('Run `python3 $_placed/scripts/brew.py`.'),
    );
    expect(placed.readAsStringSync(), _script);
  });
}
