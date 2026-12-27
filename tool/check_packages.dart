// Formats, analyzes and tests every package under packages/.
//
//   dart run tool/check_packages.dart            all packages
//   dart run tool/check_packages.dart fc_core    only the ones named
//
// Prints one line per step and the full output of the steps that fail.
// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> names) async {
  final packages = [
    for (final dir in Directory('packages').listSync().whereType<Directory>())
      if (File('${dir.path}/pubspec.yaml').existsSync())
        if (names.isEmpty ||
            names.contains(dir.uri.pathSegments.lastWhere((s) => s.isNotEmpty)))
          dir,
  ]..sort((a, b) => a.path.compareTo(b.path));

  var failed = false;
  for (final dir in packages) {
    final usesFlutter = File('${dir.path}/pubspec.yaml')
        .readAsStringSync()
        .contains('sdk: flutter');
    final hasTests =
        Directory('${dir.path}/test').existsSync() &&
        Directory('${dir.path}/test')
            .listSync(recursive: true)
            .any((f) => f.path.endsWith('_test.dart'));
    final steps = [
      [
        'dart',
        'format',
        '--output=none',
        '--set-exit-if-changed',
        'lib',
        if (hasTests) 'test',
      ],
      ['dart', 'analyze', '--fatal-infos'],
      if (hasTests)
        [usesFlutter ? 'flutter' : 'dart', 'test', '-r', 'failures-only'],
    ];
    for (final step in steps) {
      final watch = Stopwatch()..start();
      // Test runs at the same time would delete each other's copy of SQLite.
      final temporary = Directory.systemTemp.createTempSync('fc_check');
      final process = await Process.start(
        step.first,
        step.sublist(1),
        workingDirectory: dir.path,
        environment: {'TMPDIR': temporary.path},
      );
      final output = StringBuffer();
      await Future.wait([
        process.stdout.transform(utf8.decoder).forEach(output.write),
        process.stderr.transform(utf8.decoder).forEach(output.write),
      ]);
      final code = await process.exitCode;
      temporary.deleteSync(recursive: true);
      print(
        '${code == 0 ? 'ok  ' : 'FAIL'} ${dir.path}: ${step.take(2).join(' ')} '
        '(${(watch.elapsedMilliseconds / 1000).toStringAsFixed(1)} s)',
      );
      if (code != 0) {
        failed = true;
        print(output);
      }
    }
  }
  exitCode = failed ? 1 : 0;
}
