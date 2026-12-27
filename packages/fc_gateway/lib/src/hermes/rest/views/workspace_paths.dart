/// How Hermes clients see the workspace of an agent.
///
/// Clients work with absolute paths, but those of the phone never leave it:
/// the workspace is shown as the folder [root], and nothing outside exists.
abstract final class VirtualWorkspace {
  static const String root = '/workspace';

  /// The path a client sees for [relative], a path inside a workspace.
  static String of(String relative) {
    final clean = relative.replaceAll(RegExp(r'^/+|/+$'), '');
    return clean.isEmpty || clean == '.' ? root : '$root/$clean';
  }

  /// The path inside the workspace that [path] means, or null when it points
  /// somewhere else. The empty string is the workspace itself.
  ///
  /// Accepts [root], paths below it, `~` for the same, and relative paths.
  /// `..` is refused wherever it is, so no spelling leaves the folder.
  static String? relative(String path) {
    if (path.contains('\u0000') || path.contains(r'\')) return null;
    var rest = path.trim();
    if (rest == '~' || rest.startsWith('~/')) {
      rest = '$root${rest.substring(1)}';
    }
    if (rest.startsWith('file://')) return null;
    if (rest.startsWith('/')) {
      if (rest != root && !rest.startsWith('$root/')) return null;
      rest = rest.substring(root.length);
    }
    final parts = [
      for (final part in rest.split('/'))
        if (part.isNotEmpty && part != '.') part,
    ];
    return parts.contains('..') ? null : parts.join('/');
  }
}
