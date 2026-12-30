import 'dart:convert';
import 'dart:io';

import 'package:fc_runtime/src/tools/files/workspace_path.dart';
import 'package:test/test.dart';

void main() {
  late Directory base;
  late WorkspacePaths paths;
  late String root;

  setUp(() {
    base = Directory(
      Directory.systemTemp
          .createTempSync('fc_paths_')
          .resolveSymbolicLinksSync(),
    );
    addTearDown(() => base.deleteSync(recursive: true));
    root = '${base.path}/work';
    Directory('$root/dir').createSync(recursive: true);
    File('$root/dir/a.txt').writeAsStringSync('a');
    File('${base.path}/secret.txt').writeAsStringSync('secret');
    Directory('${base.path}/work-evil').createSync();
    paths = WorkspacePaths(root);
  });

  Matcher refuses(String text) => throwsA(
    isA<WorkspacePathException>().having(
      (error) => error.message,
      'message',
      contains(text),
    ),
  );

  test('resolves paths inside, existing or not', () {
    expect(paths.resolve('dir/a.txt'), '$root/dir/a.txt');
    expect(paths.resolve('./dir/../dir/a.txt'), '$root/dir/a.txt');
    expect(paths.resolve('new/deep/file'), '$root/new/deep/file');
    expect(paths.resolve('$root/dir'), '$root/dir');
    expect(paths.resolve('.'), root);
    expect(paths.resolve('..foo/..bar'), '$root/..foo/..bar');
    expect(paths.relative('$root/dir/a.txt'), 'dir/a.txt');
  });

  group('refuses', () {
    for (final path in [
      '../secret.txt', 'dir/../../secret.txt', '/etc/passwd', //
      '../work-evil/x', '..', 'dir/../../work/../secret.txt', '/',
    ]) {
      test(path, () {
        expect(() => paths.resolve(path), refuses('outside the workspace'));
      });
    }

    test('an absolute path next to the workspace with the same beginning', () {
      expect(
        () => paths.resolve('${base.path}/work-evil/x'),
        refuses('outside'),
      );
    });

    test('odd spellings', () {
      for (final path in [
        '', '  ', 'a\u0000b', 'a\nb', '~/x', '~', 'file:///etc/passwd', //
        'https://example.com/a', 'safe\u202etxt.exe', 'a\u200bb',
      ]) {
        expect(
          () => paths.resolve(path),
          throwsA(isA<WorkspacePathException>()),
          reason: jsonEncode(path),
        );
      }
      expect(() => paths.resolve('a' * 5000), refuses('too long'));
    });
  });

  group('a path of version 1', () {
    const agent = 'agents/11111111-aaaa-4bbb-8ccc-000000000001';
    const old =
        '/data/user/0/ai.flutterclaw.flutterclaw/app_flutter/flutterclaw';
    const phone = '/var/mobile/Containers/Data/Application/0A1B/Documents';

    test('is the same file here', () {
      for (final (path, here) in [
        ('$old/$agent/dir/a.txt', '$root/dir/a.txt'),
        ('$old/$agent/new/list.csv', '$root/new/list.csv'),
        ('$old/workspace/dir/a.txt', '$root/dir/a.txt'),
        ('$phone/flutterclaw/$agent/dir', '$root/dir'),
        ('$old/$agent', root),
        ('$old/$agent/', root),
        // The agent had a copy of this app among its files.
        (
          '$old/$agent/flutterclaw/workspace/a.txt',
          '$root/flutterclaw/workspace/a.txt',
        ),
      ]) {
        expect(paths.resolve(path), here, reason: path);
      }
    });

    test('leads nowhere else', () {
      Link('$root/out').createSync(base.path);
      for (final path in [
        '$old/$agent/../../../secret.txt',
        '$old/$agent/..',
        '$old/$agent/dir/../../secret.txt',
        '$old/$agent/out/secret.txt',
        '$old/$agent-evil/a.txt',
        '$old/agents/nova/a.txt',
        '$old/config.json',
        '/data/other/$agent/a.txt',
      ]) {
        expect(() => paths.resolve(path), refuses('outside'), reason: path);
      }
    });
  });

  group('the paths of several agents of version 1', () {
    const old = '/data/user/0/app/flutterclaw';
    String folder(int agent) =>
        'agents/11111111-aaaa-4bbb-8ccc-00000000000$agent';
    late String luna;
    late String nova;
    late String other;

    /// The workspace of an agent that was in [folder].
    String agent(String id, [String? folder]) {
      final home = Directory('${base.path}/agents/$id')
        ..createSync(recursive: true);
      if (folder != null) {
        File('${home.path}/origins.json')
            .writeAsStringSync(jsonEncode({'version1_folder': folder}));
      }
      return '${home.path}/workspace';
    }

    setUp(() {
      luna = agent('luna', folder(1));
      nova = agent('nova', folder(2));
      other = agent('other');
    });

    test('are for the agent that had them', () {
      for (final (workspace, own) in [(luna, folder(1)), (nova, folder(2))]) {
        expect(
          WorkspacePaths(workspace).resolve('$old/$own/list.md'),
          '$workspace/list.md',
        );
      }
      for (final (workspace, foreign) in [
        (luna, folder(2)),
        (nova, folder(1)),
        // An agent that was deleted.
        (luna, folder(3)),
        (other, folder(1)),
        (other, folder(2)),
      ]) {
        expect(
          () => WorkspacePaths(workspace).resolve('$old/$foreign/list.md'),
          refuses('outside'),
        );
      }
    });

    test('count for whoever could have had them', () {
      for (final (workspace, folder) in [
        // 2.0.0 did not note it.
        (other, folder(3)),
        // Of the time before there were several agents.
        (luna, 'workspace'),
        (nova, 'workspace'),
        (other, 'workspace'),
      ]) {
        expect(
          WorkspacePaths(workspace).resolve('$old/$folder/list.md'),
          '$workspace/list.md',
        );
      }
    });
  });

  group('symbolic links', () {
    test('may lead to another place inside', () {
      Link('$root/link').createSync('dir');
      expect(paths.resolve('link/a.txt'), '$root/dir/a.txt');
    });

    test('may not lead outside, also not for a file that is new', () {
      Link('$root/out').createSync(base.path);
      Link('$root/file').createSync('${base.path}/secret.txt');
      Link('$root/dir/up').createSync('../..');
      for (final path in [
        'out/secret.txt', 'out/new.txt', 'out/new/deep.txt', 'file', //
        'dir/up/secret.txt', 'out',
      ]) {
        expect(() => paths.resolve(path), refuses('outside'), reason: path);
      }
    });

    test('that lead nowhere or in a circle are refused', () {
      Link('$root/broken').createSync('${base.path}/not-there');
      Link('$root/loop').createSync('loop');
      expect(() => paths.resolve('broken'), refuses('broken link'));
      expect(
        () => paths.resolve('loop/x'),
        throwsA(isA<WorkspacePathException>()),
      );
    });

    test('in front of the root are followed', () {
      Link('${base.path}/alias').createSync(root);
      final aliased = WorkspacePaths('${base.path}/alias');
      expect(aliased.resolve('dir/a.txt'), '$root/dir/a.txt');
      expect(
        aliased.resolve('${base.path}/alias/dir/a.txt'),
        '$root/dir/a.txt',
      );
    });
  });

  test('a directory replaced by a link after the check is noticed', () {
    final resolved = paths.resolve('dir/a.txt');
    Directory('$root/dir').deleteSync(recursive: true);
    Directory('${base.path}/other').createSync();
    File('${base.path}/other/a.txt').writeAsStringSync('private');
    Link('$root/dir').createSync('${base.path}/other');
    expect(() => paths.readRegularFile(resolved), refuses('outside'));
    expect(() => paths.replaceFile(resolved, [1]), refuses('outside'));
    expect(File('${base.path}/other/a.txt').readAsStringSync(), 'private');
  });

  test('replacing a file that became a link replaces the link', () {
    final resolved = paths.resolve('dir/a.txt');
    File(resolved).deleteSync();
    Link(resolved).createSync('${base.path}/secret.txt');
    paths.replaceFile(resolved, utf8.encode('new'));
    expect(File('${base.path}/secret.txt').readAsStringSync(), 'secret');
    expect(FileSystemEntity.isLinkSync(resolved), isFalse);
  });

  test('writes completely, creates directories and leaves nothing behind', () {
    final resolved = paths.resolve('x/y/z.txt');
    paths
      ..replaceFile(resolved, utf8.encode('one'))
      ..replaceFile(resolved, utf8.encode('two'));
    expect(File(resolved).readAsStringSync(), 'two');
    expect(Directory('$root/x/y').listSync(), hasLength(1));
  });

  test('keeps a script executable', () {
    final script = File('$root/run.sh')..writeAsStringSync('echo');
    Process.runSync('chmod', ['755', script.path]);
    paths.replaceFile(paths.resolve('run.sh'), utf8.encode('echo 2'));
    expect(script.statSync().modeString(), 'rwxr-xr-x');
  }, testOn: 'linux');

  test('reads only regular files', () {
    expect(() => paths.readRegularFile('$root/dir'), refuses('a directory'));
    expect(() => paths.readRegularFile('$root/no'), refuses('does not exist'));
    Process.runSync('mkfifo', ['$root/pipe']);
    expect(() => paths.readRegularFile('$root/pipe'), refuses('regular'));
  }, testOn: 'linux');

  test('reads a part of a file', () {
    File('$root/n').writeAsStringSync('0123456789');
    expect(
      utf8.decode(paths.readRegularFile('$root/n', start: 3, maxBytes: 4)),
      '3456',
    );
    expect(paths.readRegularFile('$root/n', start: 50), isEmpty);
  });
}
