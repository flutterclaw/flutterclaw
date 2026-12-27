import 'package:fc_client/fc_client.dart' show ChatFile;
import 'package:fc_design/fc_design.dart';

import '../../../local/this_phone.dart';

/// How a file can be shown here.
enum FileKind {
  /// With its headings and lists.
  markdown,

  /// With colors, and in lines that are not broken.
  code,
  text,
  picture,
  audio,
  video,

  /// Only other apps know what it is.
  other;

  /// By the ending of its name. HTML is code: a page that an agent has downloaded
  /// must not run or load anything here.
  factory FileKind.of(String name) => switch (_endingOf(name)) {
    'md' || 'markdown' => markdown,
    'txt' || 'text' || 'csv' || 'tsv' || 'log' || 'rtf' || '' => text,
    'png' || 'jpg' || 'jpeg' || 'gif' || 'webp' || 'bmp' || 'heic' => picture,
    'mp3' || 'm4a' || 'wav' || 'ogg' || 'opus' || 'flac' || 'aac' => audio,
    'mp4' || 'mov' || 'webm' || 'mkv' => video,
    final ending when _codes.contains(ending) => code,
    _ => other,
  };

  static const Set<String> _codes = {
    'bat', 'c', 'cc', 'cfg', 'conf', 'cpp', 'cs', 'css', 'dart', 'diff', //
    'env', 'go', 'gradle', 'graphql', 'h', 'hpp', 'htm', 'html', 'ini', //
    'java', 'js', 'json', 'jsonl', 'jsx', 'kt', 'kts', 'lua', 'm', 'mjs', //
    'patch', 'php', 'pl', 'properties', 'proto', 'ps1', 'py', 'r', 'rb', //
    'rs', 'scss', 'sh', 'sql', 'svg', 'swift', 'tex', 'toml', 'ts', 'tsx', //
    'vue', 'xml', 'yaml', 'yml', 'zsh',
  };

  bool get isText => this == markdown || this == code || this == text;

  FcIcon get icon => switch (this) {
    markdown || text || other => FcIcon.document,
    code => FcIcon.code,
    picture => FcIcon.image,
    audio => FcIcon.audio,
    video => FcIcon.video,
  };
}

/// The word that tells the highlighter what to look for.
String languageOf(String name) => switch (_endingOf(name)) {
  'htm' || 'html' || 'svg' || 'vue' => 'xml',
  final ending => ending,
};

String _endingOf(String name) {
  final dot = name.lastIndexOf('.');
  return dot < 1 ? '' : name.substring(dot + 1).toLowerCase();
}

/// The folder [path] is in, `.` for the first one.
String folderOf(String path) {
  final slash = path.lastIndexOf('/');
  return slash < 1 ? '.' : path.substring(0, slash);
}

String nameOf(String path) => path.split('/').last;

String pathIn(String folder, String name) =>
    folder == '.' || folder.isEmpty ? name : '$folder/$name';

/// A file of an agent for other apps. Read when they want it.
final class AgentFile extends ChatFile {
  AgentFile(this._home, this._agentId, FileEntry entry)
    : path = entry.path,
      super(
        id: '$_agentId/${entry.path}@${entry.modifiedAt.toIso8601String()}',
        name: entry.name,
        mimeType: _typeOf(entry.name),
        size: entry.bytes,
      );

  /// The runtime takes and gives a file in one piece, and none that is larger.
  static const int mostBytes = 50 * 1000 * 1000;

  final PhoneAgents _home;
  final String _agentId;
  final String path;

  @override
  Stream<List<int>> open() => Stream.fromFuture(_home.readFile(_agentId, path));

  static String _typeOf(String name) => switch (_endingOf(name)) {
    'png' => 'image/png',
    'jpg' || 'jpeg' => 'image/jpeg',
    'gif' => 'image/gif',
    'webp' => 'image/webp',
    'heic' => 'image/heic',
    'svg' => 'image/svg+xml',
    'mp3' => 'audio/mpeg',
    'm4a' => 'audio/mp4',
    'wav' => 'audio/wav',
    'mp4' => 'video/mp4',
    'mov' => 'video/quicktime',
    'pdf' => 'application/pdf',
    'zip' => 'application/zip',
    'json' => 'application/json',
    'html' || 'htm' => 'text/html',
    'md' || 'markdown' => 'text/markdown',
    'csv' => 'text/csv',
    'ics' => 'text/calendar',
    'vcf' => 'text/vcard',
    'docx' =>
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'xlsx' =>
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'pptx' =>
      'application/vnd.openxmlformats-officedocument.presentationml'
          '.presentation',
    _ when FileKind.of(name).isText => 'text/plain',
    _ => 'application/octet-stream',
  };
}
