import '../support/tool_fixture.dart';

void main() {
  late ToolFixture fixture;
  setUp(() => fixture = ToolFixture.create());

  ToolMatch match(String name, [JsonMap arguments = const {}]) {
    final found = fixture.tools.match(
      ToolCallPart(
        id: 'c',
        name: name,
        argumentsJson: canonicalJson(arguments),
      ),
      agent: fixture.agent,
      by: owner,
    );
    return found.match ?? (throw StateError(found.message));
  }

  bool together(ToolMatch a, ToolMatch b) {
    final one = fixture.tools.canJoin(a, [b], fixture.workspace);
    final other = fixture.tools.canJoin(b, [a], fixture.workspace);
    expect(one, other, reason: 'The order must not matter');
    return one;
  }

  ToolMatch read(String path) => match('read_file', {'path': path});
  ToolMatch write(String path) =>
      match('write_file', {'path': path, 'content': 'x'});

  test('reading tools run together', () {
    expect(together(read('a'), read('a')), isTrue);
    expect(together(read('a'), match('web_search', {'query': 'x'})), isTrue);
  });

  test('writing tools only with other paths', () {
    expect(together(write('a'), write('b')), isTrue);
    expect(together(write('a'), write('a')), isFalse);
    expect(together(write('a'), read('a')), isFalse);
    expect(together(write('a'), read('b')), isTrue);
    expect(together(write('dir/a'), read('dir')), isFalse);
    expect(together(write('dir/a'), read('.')), isFalse);
    expect(together(write('./x/../a'), read('a')), isFalse);
    expect(together(write('${fixture.workspace}/a'), read('a')), isFalse);
    // The file system of the phone may not tell them apart.
    expect(together(write('A.txt'), read('a.txt')), isFalse);
    expect(
      together(write('a'), match('search_files', {'pattern': 'x'})),
      isFalse,
    );
  });

  test('a patch counts with all files it touches', () {
    final patch = match('patch', {
      'mode': 'patch',
      'patch':
          '*** Begin Patch\n*** Update File: a\n-x\n+y\n'
          '*** Move File: b -> c\n*** End Patch',
    });
    expect(together(patch, read('a')), isFalse);
    expect(together(patch, read('c')), isFalse);
    expect(together(patch, read('d')), isTrue);
  });

  test('whatever may ask or do more runs alone', () {
    fixture.tools.register(
      FakeTool('send', risk: ToolRisk.outbound, isParallelSafe: true),
    );
    expect(together(match('send'), read('a')), isFalse);
    expect(
      together(match('clarify', {'questions': <Object?>[]}), read('a')),
      isFalse,
    );
    expect(
      together(
        match('tool_call', {
          'calls': [
            {
              'name': 'read_file',
              'arguments': {'path': 'a'},
            },
            {
              'name': 'read_file',
              'arguments': {'path': 'b'},
            },
          ],
        }),
        read('c'),
      ),
      isFalse,
    );
    expect(fixture.tools.canJoin(match('send'), [], '/'), isTrue);
  });
}
