/// Every way to write [path], a directory of the app, with [path] itself first.
///
/// The system has several names for the same place, and a command or a tool
/// answers with the one it likes: on Android the directory of an app is below
/// `/data/data` and below `/data/user/0`, and on iOS `/var` is a link into
/// `/private`.
Set<String> spellingsOf(String path) {
  final clean = path.endsWith('/') ? path.substring(0, path.length - 1) : path;
  if (_android.firstMatch(clean) case final match?) {
    final rest = match[2]!;
    return {clean, '/data/data/$rest', '/data/user/${match[1] ?? '0'}/$rest'};
  }
  if (_apple.firstMatch(clean) case final match?) {
    return {clean, match[1]!, '/private${match[1]}'};
  }
  return {clean};
}

final RegExp _android = RegExp(r'^/data/(?:data|user/(\d+))/(.+)$');
final RegExp _apple = RegExp(r'^(?:/private)?(/var/.+)$');
