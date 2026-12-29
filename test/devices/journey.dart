/// What a person does with the app, one step a line, so that the same journey
/// runs in a test on this computer, on an iPhone and on an Android phone.
///
/// Empty lines and lines that begin with `#` are left out. A step may begin with
/// what it is for: `ios:`, `android:`, `phone:`, `tablet:`, `full:` for the
/// edition with Linux and `play:` for the one of Google Play. All of them have to fit. The verbs are described in
/// docs/device-tests.md.
///
/// `JourneyUITests.swift` and `Journey.kt` read the same format.
library;

final class JourneyStep {
  const JourneyStep(this.line, this.verb, this.argument);

  /// Counted from 1, for whoever has to find it.
  final int line;
  final String verb;
  final String argument;

  @override
  String toString() => 'line $line: $verb $argument'.trimRight();
}

final class JourneyChapter {
  JourneyChapter(this.name);

  final String name;
  final List<JourneyStep> steps = [];
}

final _only = RegExp(r'^(ios|android|phone|tablet|full|play):\s*');

/// Reads the chapters for a device with these [traits], such as `ios` and
/// `phone`.
List<JourneyChapter> readJourney(String text, {required Set<String> traits}) {
  final chapters = <JourneyChapter>[];
  for (final (index, line) in text.split('\n').indexed) {
    var step = line.trim();
    if (step.isEmpty || step.startsWith('#')) continue;
    var fits = true;
    for (
      var match = _only.firstMatch(step);
      match != null;
      match = _only.firstMatch(step)
    ) {
      fits = fits && traits.contains(match[1]);
      step = step.substring(match.end);
    }
    if (!fits) continue;
    final space = step.indexOf(' ');
    final verb = space < 0 ? step : step.substring(0, space);
    final argument = space < 0 ? '' : step.substring(space + 1).trim();
    if (verb == 'chapter') {
      chapters.add(JourneyChapter(argument));
    } else {
      chapters.last.steps.add(JourneyStep(index + 1, verb, argument));
    }
  }
  return chapters;
}
