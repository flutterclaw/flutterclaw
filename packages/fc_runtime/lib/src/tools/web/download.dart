import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:path/path.dart' as p;

import '../../api/tool.dart';
import '../../services/media/mime_sniffer.dart';
import '../files/workspace_files.dart';
import '../net/safe_http.dart';
import '../tool_failure.dart';

/// Larger than what a phone should take over for a model that asks.
const int maxDownloadBytes = 50 * 1024 * 1024;

/// Over mobile data, which the user pays for.
const int maxMeteredDownloadBytes = 10 * 1024 * 1024;

/// Where files go that are not given a path.
const String downloadsFolder = 'downloads';

/// A file that was saved from the web.
typedef Download = ({String path, int bytes, String mimeType, Uri url});

/// Saves what is at [url] into the workspace of [context].
///
/// Without a [path] it goes to [downloadsFolder] under the name the server
/// gives it. No file is ever replaced: a stranger would decide what stands in
/// it.
Future<Download> downloadInto(
  SafeHttp http,
  ToolContext context,
  Uri url, {
  String? path,
  bool isMetered = false,
  Reach reach = const PublicReach(),
}) => saveDownload(
  context,
  url,
  () => http.send(
    'GET',
    url,
    cancel: context.cancel,
    keepsToSite: context.keepsToSite,
    reach: reach,
    headers: const {'Accept': '*/*'},
  ),
  path: path,
  isMetered: isMetered,
);

/// Saves what [fetch] gets from [url], by the rules of [downloadInto].
///
/// [noPage] is what to say when a web page comes instead of a file, which is
/// then not saved. Without it a page is a file like all others.
Future<Download> saveDownload(
  ToolContext context,
  Uri url,
  Future<SafeHttpResponse> Function() fetch, {
  String? path,
  bool isMetered = false,
  String? noPage,
}) async {
  final files = WorkspaceFiles(context);
  // Before anything is asked of the server.
  final wanted = path == null ? null : _target(files, path);
  final limit = isMetered ? maxMeteredDownloadBytes : maxDownloadBytes;
  final tooLarge = ToolFailure(
    'The file is larger than ${formatBytes(limit)}'
    '${isMetered ? ', the most while the phone uses mobile data' : ''}. '
    'Nothing was saved.',
    wasExecuted: true,
  );
  final response = await fetch();
  if (!response.isOk) {
    response.discard();
    throw ToolFailure(
      '${url.host} answered with an error (${response.status}). Nothing was '
      'saved.',
      wasExecuted: true,
    );
  }
  if ((int.tryParse(response.header('content-length') ?? '') ?? 0) > limit) {
    response.discard();
    throw tooLarge;
  }
  final (:bytes, :wasCut) = await response.read(
    maxBytes: limit,
    timeout: const Duration(minutes: 4),
  );
  if (wasCut) throw tooLarge;
  if (bytes.isEmpty) {
    throw ToolFailure('${url.host} sent no content.', wasExecuted: true);
  }
  final head = Uint8List.sublistView(
    bytes,
    0,
    bytes.length < 8192 ? bytes.length : 8192,
  );
  final disposition = response.header('content-disposition');
  if (noPage != null &&
      !_isOffered(disposition) &&
      !_pageName.hasMatch(url.path) &&
      _pageTypes.contains(
        sniffMimeType(head, declared: response.mimeType, name: ''),
      )) {
    throw ToolFailure(noPage, wasExecuted: true);
  }
  final String resolved;
  final String mimeType;
  if (wanted == null) {
    final name = _nameFor(disposition, response.url);
    mimeType = sniffMimeType(head, declared: response.mimeType, name: name);
    resolved = _freePlace(files, withEnding(name, mimeType));
  } else {
    mimeType = sniffMimeType(
      head,
      declared: response.mimeType,
      name: p.posix.basename(wanted),
    );
    // Looked at again: somebody else may have written it meanwhile.
    resolved = _target(files, path!);
  }
  files.write(resolved, bytes);
  return (
    path: files.relative(resolved),
    bytes: bytes.length,
    mimeType: mimeType,
    url: response.url,
  );
}

/// Whether the server calls what it sends a file, whatever is in it.
bool _isOffered(String? disposition) =>
    disposition != null &&
    disposition.trimLeft().toLowerCase().startsWith('attachment');

final RegExp _pageName = RegExp(r'\.x?html?$', caseSensitive: false);
const Set<String> _pageTypes = {'text/html', 'application/xhtml+xml'};

/// The place [path] stands for, which must be new and must not be the
/// instructions the agent follows.
String _target(WorkspaceFiles files, String path) {
  final resolved = files.resolveForWriting(path);
  if (files.areInstructions([path])) {
    throw const ToolFailure(
      'A file from the web cannot become the instructions of the agent. '
      'Choose another path.',
    );
  }
  if (files.exists(resolved)) {
    throw ToolFailure(
      '${files.relative(resolved)} exists. A download replaces nothing: choose '
      'another path.',
    );
  }
  return resolved;
}

String _freePlace(WorkspaceFiles files, String name) =>
    freePlaceIn(downloadsFolder, files, name);

/// [name] in [folder], with a number when it is taken.
String freePlaceIn(String folder, WorkspaceFiles files, String name) {
  final ending = p.posix.extension(name);
  final stem = name.substring(0, name.length - ending.length);
  for (var number = 1; number <= 1000; number++) {
    final candidate = '$folder/$stem${number == 1 ? '' : '-$number'}$ending';
    final resolved = files.resolveForWriting(candidate);
    if (!files.exists(resolved)) return resolved;
  }
  throw const ToolFailure(
    'There are too many files of this name. Give a path.',
  );
}

/// The name a server gives a file, or the end of its address.
String _nameFor(String? disposition, Uri url) {
  final given = disposition == null
      ? null
      : _extendedName(disposition) ??
            RegExp(
              'filename="([^"]*)"|filename=([^;]+)',
              caseSensitive: false,
            ).firstMatch(disposition)?.groups([1, 2]).nonNulls.firstOrNull;
  return safeFileName(given ?? lastPartOf(url) ?? '');
}

/// What can stay of a [name] that a stranger gave a file: characters that mean
/// nothing to a shell or a file system.
String safeFileName(String name) {
  final raw = name.split(RegExp(r'[/\\]')).last;
  final clean = raw
      .replaceAll(RegExp(r'[^\p{L}\p{N}\p{M}._-]+', unicode: true), '-')
      .replaceAll(RegExp(r'-{2,}|\.{2,}'), '-')
      .replaceFirst(RegExp(r'^[-._]+'), '')
      .replaceFirst(RegExp(r'[-._]+$'), '');
  if (clean.isEmpty) return 'download';
  if (clean.length <= 60) return clean;
  final ending = p.posix.extension(clean);
  return ending.length > 10
      ? clean.substring(0, 60)
      : '${clean.substring(0, 60 - ending.length)}$ending';
}

/// `filename*=UTF-8''r%C3%A9sum%C3%A9.pdf`, the form for names beyond ASCII.
String? _extendedName(String disposition) {
  final match = RegExp(
    r"filename\*=utf-8'[^']*'([^;\s]+)",
    caseSensitive: false,
  ).firstMatch(disposition);
  return match == null ? null : decodedPart(match[1]!);
}

/// [name], with an ending that says what it is when it has none.
String withEnding(String name, String mimeType) {
  if (p.posix.extension(name).isNotEmpty) return name;
  final ending = const {
    'application/pdf': 'pdf',
    'application/zip': 'zip',
    'application/json': 'json',
    'image/jpeg': 'jpg',
    'image/png': 'png',
    'image/gif': 'gif',
    'image/webp': 'webp',
    'audio/mpeg': 'mp3',
    'audio/mp4': 'm4a',
    'audio/ogg': 'ogg',
    'video/mp4': 'mp4',
    'text/plain': 'txt',
    'text/html': 'html',
    'text/csv': 'csv',
  }[mimeType];
  return ending == null ? name : '$name.$ending';
}
