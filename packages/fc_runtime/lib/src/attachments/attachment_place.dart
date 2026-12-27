import 'dart:convert';

import 'package:fc_llm/fc_llm.dart';

/// Where the files of messages are in the workspace of an agent.
const String attachmentsFolder = 'attachments';

/// The path of [file] in the workspace, such as
/// `attachments/report-1f0c9a2b.pdf`.
///
/// It follows from the name and the content alone. So two files with the same
/// name have two places and a file that is sent again has the old one, and a
/// conversation that was branched, shortened or imported still names the right
/// one without anything being stored.
///
/// The name can come from a stranger. What is left of it are letters, digits
/// and `.`, `_`, `-`, so that it means nothing to a shell or a file system.
String attachmentPlace(MediaPart file) {
  final name = (file.name ?? '').split(RegExp(r'[/\\]')).last;
  final dot = name.lastIndexOf('.');
  final ending = dot < 0 ? '' : name.substring(dot + 1);
  final hasEnding = _ending.hasMatch(ending);
  final stem = _clean(hasEnding ? name.substring(0, dot) : name);
  final extension = hasEnding ? ending : _endingOf(file.mimeType);
  final hash = file.blob.sha256;
  return '$attachmentsFolder/${stem.isEmpty ? 'file' : stem}-'
      '${hash.length < 8 ? hash : hash.substring(0, 8)}'
      '${extension.isEmpty ? '' : '.$extension'}';
}

/// Finds places made by [attachmentPlace] in what a tool was called with. The
/// first group is the name, the second the beginning of the hash.
final RegExp attachmentName = RegExp(
  r'([\p{L}\p{N}\p{M}._-]+-([0-9a-f]{8})(?:\.[A-Za-z0-9]{1,10})?)(?![\p{L}\p{N}_-])',
  unicode: true,
);

/// Whether [path] leads into the folder of the attachments.
bool isInAttachments(String path) {
  final parts = path
      .trim()
      .split('/')
      .where((part) => part.isNotEmpty && part != '.');
  return parts.any((part) => part.toLowerCase() == attachmentsFolder);
}

final RegExp _ending = RegExp(r'^[A-Za-z0-9]{1,10}$');

String _clean(String stem) {
  final clean = stem
      .replaceAll(RegExp(r'[^\p{L}\p{N}\p{M}._-]+', unicode: true), '-')
      .replaceAll(RegExp(r'-{2,}|\.{2,}'), '-')
      .replaceFirst(RegExp(r'^[-._]+'), '')
      .replaceFirst(RegExp(r'[-._]+$'), '');
  // File systems count bytes, up to 255 of them.
  final out = StringBuffer();
  var bytes = 0;
  for (final rune in clean.runes.take(60)) {
    final char = String.fromCharCode(rune);
    bytes += utf8.encode(char).length;
    if (bytes > 180) break;
    out.write(char);
  }
  return out.toString();
}

String _endingOf(String mimeType) => switch (mimeType) {
  'image/jpeg' => 'jpg',
  'image/png' => 'png',
  'image/gif' => 'gif',
  'image/webp' => 'webp',
  'image/heic' => 'heic',
  'audio/ogg' || 'audio/opus' => 'ogg',
  'audio/mpeg' => 'mp3',
  'audio/mp4' => 'm4a',
  'audio/wav' => 'wav',
  'video/mp4' => 'mp4',
  'application/pdf' => 'pdf',
  'text/plain' => 'txt',
  _ => '',
};
