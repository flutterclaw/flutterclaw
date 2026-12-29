import 'dart:ui' show Rect;

import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../camera/temp_files.dart';
import 'handed_files.dart';
import 'lost_answer.dart';

/// The sheet of the system with which something goes to another app.
typedef ShowShareSheet = Future<bool> Function({
  String? text,
  String? subject,
  List<String> paths,
  Rect? from,
});

/// Shares copies, because the other app reads them when it likes.
final class ShareSheet {
  ShareSheet({required this._files, this._show = _showWithPlugin});

  final TemporaryFiles _files;
  final ShowShareSheet _show;
  bool _isOpen = false;

  /// Whether the sheet is open now. A second one would close the first on
  /// Android and never come up on iOS.
  bool get isOpen => _isOpen;

  /// [paths] must be files that nobody else changes, see [copies].
  ///
  /// Returns false when the user closed it. What they did with it is not known
  /// everywhere, and counts as shared then.
  Future<bool> show({
    String? text,
    String? subject,
    List<String> paths = const [],
    Rect? from,
  }) async {
    if (_isOpen) throw const ShareSheetOpen();
    _isOpen = true;
    try {
      return await _show(
        text: text == null || text.isEmpty ? null : text,
        subject: subject,
        paths: paths,
        from: from,
      );
    } finally {
      _isOpen = false;
    }
  }

  Future<List<String>> copies(List<String> paths) async {
    final names = distinctNames([
      for (final path in paths) plainName(p.basename(path)),
    ]);
    return [
      for (final (i, path) in paths.indexed)
        await _files.copyOf(path, names[i]),
    ];
  }

  static Future<bool> _showWithPlugin({
    String? text,
    String? subject,
    List<String> paths = const [],
    Rect? from,
  }) async {
    final sharing = SharePlus.instance.share(
      ShareParams(
        text: text,
        subject: subject,
        files: paths.isEmpty ? null : [for (final path in paths) XFile(path)],
        sharePositionOrigin: from,
        // Both are for the web.
        downloadFallbackEnabled: false,
        mailToFallbackEnabled: false,
      ),
    );
    return unlessLost(
      sharing.then((result) => result.status != ShareResultStatus.dismissed),
      // The sheet went with the window.
      orElse: () => false,
    );
  }
}

final class ShareSheetOpen implements Exception {
  const ShareSheetOpen();
}

/// [names] with a number where one comes twice. The plugin for Android puts all
/// files into one directory, where the second would take the place of the first.
List<String> distinctNames(List<String> names) {
  final taken = <String>{};
  return [
    for (final name in names)
      () {
        final ending = p.extension(name);
        final stem = p.basenameWithoutExtension(name);
        var next = name;
        for (var i = 2; !taken.add(next.toLowerCase()); i++) {
          next = '$stem $i$ending';
        }
        return next;
      }(),
  ];
}
