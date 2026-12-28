import 'package:fc_gateway/src/api/path_scrubber.dart';
import 'package:fc_gateway/src/hermes/wire/path_veil.dart';
import 'package:fc_gateway/src/path_stream.dart';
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

  test('ordinary text does not wait', () {
    final stream = PathScrubber(host.runtime).stream();

    expect(stream.add('Two apples and'), 'Two apples and');
    expect(stream.add(' 1/2 of a pear, in /tmp.'), ' 1/2 of a pear, in /tmp.');
    expect(stream.add(' Then /'), ' Then ', reason: 'a path may begin here');
    expect(stream.add('or not'), '/or not');
  });
}
