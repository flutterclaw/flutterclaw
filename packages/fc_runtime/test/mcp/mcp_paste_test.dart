import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

McpWish only(String text) {
  final paste = McpPaste.read(text);
  expect(paste.problem, isNull, reason: text);
  return paste.wishes.single;
}

void main() {
  test('an address is left to the one who knows addresses', () {
    for (final text in [
      'https://mcp.example.com/mcp',
      'mcp.example.com',
      'nas:8080/mcp',
      'homeserver',
      '',
    ]) {
      final paste = McpPaste.read(text);
      expect(paste.isAddress, isTrue, reason: text);
      expect(paste.wishes, isEmpty);
    }
  });

  test('a command is taken apart as a shell does it', () {
    final wish = only(
      r'''$ LEVEL=2 GITHUB_TOKEN=<your token> npx -y "@modelcontextprotocol/server-github" 'a b' c\ d''',
    );
    expect(wish.program!.command, 'npx');
    expect(wish.program!.arguments, [
      '-y', '@modelcontextprotocol/server-github', 'a b', 'c d', //
    ]);
    expect(wish.program!.variables, {'LEVEL', 'GITHUB_TOKEN'});
    expect(wish.values, {'LEVEL': '2'});
    expect(wish.name, 'github');
  });

  test('several commands and redirections are refused', () {
    for (final text in [
      'npm install x && npx x',
      'npx x | sh',
      'npx x > file',
      'npx x; rm y',
      'npx "x',
    ]) {
      expect(
        McpPaste.read(text).problem,
        McpPasteProblem.severalCommands,
        reason: text,
      );
    }
  });

  test('the configuration that pages show is read', () {
    const server = '''
"github": {
  "command": "npx",
  "args": ["-y", "@modelcontextprotocol/server-github"],
  "env": {"GITHUB_PERSONAL_ACCESS_TOKEN": "<YOUR_TOKEN>", "LEVEL": 2}
}''';
    for (final text in [
      '{"mcpServers": {$server}}',
      '{"servers": {$server}}',
      '{"mcp": {"servers": {$server}}}',
      '{"mcp_servers": {$server}}',
      '{$server}',
      server,
      '"mcpServers": {$server,}',
      '// settings.json\n{"mcpServers": {$server}}',
      '''
mcp_servers:
  github:
    command: npx
    args: ["-y", "@modelcontextprotocol/server-github"]
    env:
      GITHUB_PERSONAL_ACCESS_TOKEN: "<YOUR_TOKEN>"
      LEVEL: 2
''',
    ]) {
      final wish = only(text);
      expect(wish.name, 'github', reason: text);
      expect(
        wish.program!.line,
        'npx -y @modelcontextprotocol/server-github',
        reason: text,
      );
      expect(wish.program!.variables, {
        'GITHUB_PERSONAL_ACCESS_TOKEN', 'LEVEL', //
      });
      expect(wish.values, {'LEVEL': '2'});
    }
  });

  test('several servers and one with an address', () {
    final wishes = McpPaste.read('''
{"mcpServers": {
  "time": {"command": "uvx", "args": ["mcp-server-time"]},
  "web": {"type": "http", "url": "https://mcp.example.com",
          "headers": {"Authorization": "Bearer abc", "X-Team": "1"}}
}}''').wishes;
    expect([for (final wish in wishes) wish.name], ['time', 'web']);
    expect(wishes.last.url, 'https://mcp.example.com');
    expect(wishes.last.token, 'abc');
    expect(wishes.last.headers, {'X-Team': '1'});
  });

  test('what is no configuration of servers is told', () {
    expect(McpPaste.read('{"a": 1').problem, McpPasteProblem.unreadable);
    expect(McpPaste.read('{"a": 1}').problem, McpPasteProblem.noServer);
    expect(McpPaste.read('{"mcpServers": {}}').problem, isNotNull);
  });

  test('secrets in arguments become variables', () {
    final wish = only(
      'npx server --api-key abc123 --token=def456 --port 80 '
      r'--url ${input:site-url}',
    );
    expect(wish.program!.arguments, [
      'server', '--api-key', r'${API_KEY}', r'--token=${TOKEN}', //
      '--port', '80', '--url', r'${SITE_URL}',
    ]);
    expect(wish.values, {'API_KEY': 'abc123', 'TOKEN': 'def456'});
    expect(wish.program!.variables, {'API_KEY', 'TOKEN', 'SITE_URL'});
  });

  test('a changed command keeps its variables as they are written', () {
    final wish = McpPaste.read(
      r'npx other --key=${api_key}',
      known: const {'api_key', 'Level'},
    ).wishes.single;
    expect(wish.program!.arguments.last, r'--key=${api_key}');
    expect(wish.program!.variables, {'api_key', 'Level'});
    expect(wish.values, isEmpty);
  });

  test('the same program is told from another one', () {
    String of(String line) => McpProgramKind.of(only(line).program!).source;
    for (final (one, other) in [
      ('npx -y @a/files /one', 'npx -y @a/files@1.2 /two /three'),
      ('npx -p @a/files@2 files x', 'npx -p @a/files files'),
      ('uvx tool==1.0', 'uvx tool==1.1 --all'),
      (
        'uvx --from git+https://a.example/b@v1 b', //
        'uvx --from git+https://a.example/b@v2 b',
      ),
    ]) {
      expect(of(one), of(other), reason: other);
    }
    for (final (one, other) in [
      ('npx -y @a/files', 'npx -y @b/files'),
      ('npx files', 'npx files@npm:other'),
      ('npx files', 'npx --registry https://b.example files'),
      ('npx -p a b', 'npx -p a c'),
      ('npx files', 'uvx files'),
      (
        'uvx --from a --index-url https://a.example b', //
        'uvx --from a --index-url https://b.example b',
      ),
      ('python one.py', 'python two.py'),
      ('sh -c "a b"', 'sh -c "a c"'),
    ]) {
      expect(of(one), isNot(of(other)), reason: other);
    }
  });

  test('what a command needs and downloads', () {
    void check(
      String line,
      List<String> needs, [
      McpRegistry? registry,
      String? package,
    ]) {
      final kind = McpProgramKind.of(only(line).program!);
      expect(kind.needs, needs, reason: line);
      expect(kind.registry, registry, reason: line);
      expect(kind.package, package, reason: line);
    }

    check('npx -y a/b@1', ['nodejs', 'npm'], McpRegistry.npm, 'a/b@1');
    check(
      'npx --package=@a/b tool',
      ['nodejs', 'npm'],
      McpRegistry.npm,
      '@a/b',
    );
    check(
      'uvx --python 3.12 mcp-server-time --utc',
      ['python3', 'uv'],
      McpRegistry.pypi,
      'mcp-server-time',
    );
    check(
      'uvx --from git+https://example.com/a.git tool',
      ['python3', 'uv', 'git'],
      McpRegistry.pypi,
      'git+https://example.com/a.git',
    );
    check('uv run server.py', ['python3', 'uv']);
    check('python server.py', ['python3']);
    check('/root/server --port 1', []);
    expect(
      McpProgramKind.of(only('docker run -i x').program!).isContainer,
      isTrue,
    );
  });

  test('a name is made from the program', () {
    for (final MapEntry(key: line, value: name) in {
      'npx -y @modelcontextprotocol/server-filesystem /a': 'filesystem',
      'uvx mcp-server-time': 'time',
      'npx @playwright/mcp@latest': 'playwright',
      'uvx --from git+https://example.com/some-mcp.git tool': 'some',
      'python3 weather_server.py': 'weather',
      'node build/index.js': 'index',
    }.entries) {
      expect(only(line).name, name, reason: line);
    }
  });
}
