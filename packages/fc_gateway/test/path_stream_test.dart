import 'package:fc_gateway/src/api/path_scrubber.dart';
import 'package:fc_gateway/src/hermes/wire/path_veil.dart';
import 'package:fc_gateway/src/path_spellings.dart';
import 'package:fc_gateway/src/path_stream.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

void main() {
  late TestRuntime host;

  setUp(() async => host = await TestRuntime.open());
  tearDown(() => host.close());

  /// Every way to cut [text] into two pieces, and the one into single
  /// characters, must give what [whole] makes of the text as one.
  void expectCutAnywhere(
    PathStream Function() stream,
    String Function(String) whole,
    String text,
  ) {
    String through(List<String> pieces) {
      final open = stream();
      final sent = StringBuffer();
      for (final piece in pieces) {
        sent.write(open.add(piece));
      }
      sent.write(open.close());
      return '$sent';
    }

    for (var at = 0; at <= text.length; at++) {
      expect(
        through([text.substring(0, at), text.substring(at)]),
        whole(text),
        reason: 'cut at $at',
      );
    }
    expect(through(text.split('')), whole(text), reason: 'single characters');
  }

  String sample(String root, String home) =>
      'See $root/notes/a.md and $root, then $home/x.db or ${home}rest and '
      '$root-old/b. Not a path: /tmp/a, 1/2, ${root.substring(0, 5)}';

  test('the paths of the API never leave in two parts', () {
    final home = host.runtime.identity.home;
    final scrub = PathScrubber(host.runtime);
    final text = sample(host.runtime.agents.all.first.workspace, home);

    expect(scrub.text(text), isNot(contains(home)));
    expectCutAnywhere(scrub.stream, scrub.text, text);
  });

  test('the paths of Hermes never leave in two parts', () {
    final home = host.runtime.identity.home;
    final veil = PathVeil(host.runtime);
    final text = sample(host.runtime.agents.all.first.workspace, home);

    expect(veil(text), isNot(contains('$home/')));
    expectCutAnywhere(veil.stream, veil.call, text);
  });

  for (final (platform, home, others) in const [
    (
      'Android',
      '/data/user/0/ai.app/files',
      ['/data/data/ai.app/files', '/data/user/0/ai.app/files'],
    ),
    (
      'Android, by its other name',
      '/data/data/ai.app/files',
      ['/data/data/ai.app/files', '/data/user/0/ai.app/files'],
    ),
    (
      'iOS',
      '/var/mobile/Containers/1/files/',
      [
        '/var/mobile/Containers/1/files',
        '/private/var/mobile/Containers/1/files',
      ],
    ),
  ]) {
    test('no spelling of a path of $platform leaves', () {
      final phone = _PhoneAt(home);
      final veil = PathVeil(phone);
      final scrub = PathScrubber(phone);
      final text = [
        for (final other in others) '$other/agents/a/x.md and $other/y.db',
      ].join(', ');

      expect(
        veil(text),
        others.map((_) => '/workspace/x.md and /phone/y.db').join(', '),
      );
      expect(scrub.text(text), others.map((_) => 'x.md and ~/y.db').join(', '));
      expectCutAnywhere(veil.stream, veil.call, text);
      expectCutAnywhere(scrub.stream, scrub.text, text);
    });
  }

  test('the directory of another user of the phone has its number', () {
    expect(spellingsOf('/data/user/10/ai.app/files'), {
      '/data/user/10/ai.app/files',
      '/data/data/ai.app/files',
    });
    expect(spellingsOf('/home/me/files'), {'/home/me/files'});
  });

  test('ordinary text does not wait', () {
    final stream = PathScrubber(host.runtime).stream();

    expect(stream.add('Two apples and'), 'Two apples and');
    expect(stream.add(' 1/2 of a pear, in /tmp.'), ' 1/2 of a pear, in /tmp.');
    expect(stream.add(' Then /'), ' Then ', reason: 'a path may begin here');
    expect(stream.add('or not'), '/or not');
  });
}

/// A phone with its data in [_home] and one agent that works below it.
final class _PhoneAt implements ClawRuntime, AgentService {
  _PhoneAt(this._home);

  final String _home;

  @override
  AgentService get agents => this;

  @override
  List<AgentProfile> get all => [
    AgentProfile(
      id: 'a',
      name: 'A',
      home: _home,
      workspace: '${_home.replaceFirst(RegExp(r'/$'), '')}/agents/a',
      createdAt: DateTime(2026),
    ),
  ];

  @override
  RuntimeIdentity get identity => RuntimeIdentity(
    installId: 'i',
    instanceId: 'i',
    authorityEpoch: 1,
    version: '1',
    startedAt: DateTime(2026),
    home: _home,
  );

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
