import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../server/request.dart';
import 'rest_context.dart';
import 'rest_error.dart';
import 'rest_input.dart';
import 'views/file_types.dart';
import 'views/shared_files.dart';
import 'views/workspace_paths.dart';

/// Text above this size is shown shortened, unless the client asks for all.
const int _previewBytes = 512 * 1024;

/// `/api/fs`: the files of the workspace of an agent, shown as `/workspace`,
/// and the files of messages, shown under `/media`.
void addFsRoutes(RestContext rest) {
  rest
    ..on('GET', '/api/fs/default-cwd', (request, _) {
      rest.agentOfRequest(request);
      return HttpReply.json(const {'cwd': VirtualWorkspace.root, 'branch': ''});
    })
    ..on('GET', '/api/fs/git-root', (request, _) {
      workspacePath(request.requireQuery('path'));
      return HttpReply.json(const {'root': null});
    })
    ..on('GET', '/api/fs/list', (request, _) => _list(rest, request))
    ..on('GET', '/api/fs/read-text', (request, _) => _readText(rest, request))
    ..on('GET', '/api/fs/read-data-url', (request, _) async {
      final file = await _file(rest, request);
      return HttpReply.json({'dataUrl': await dataUrlOf(file)});
    })
    ..on('GET', '/api/fs/stat', (request, _) => _stat(rest, request))
    ..on('GET', '/api/fs/download', (request, _) async {
      return downloadReply(await _file(rest, request));
    })
    ..on('POST', '/api/fs/write-text', (request, _) => _write(rest, request))
    ..on('POST', '/api/fs/rename', (request, _) => _rename(rest, request));
}

Future<SharedFile> _file(RestContext rest, GatewayRequest request) =>
    sharedFile(
      rest.runtime,
      rest.agentOfRequest(request).id,
      request.requireQuery('path'),
    );

/// The content of [file] as a `data:` URL.
Future<String> dataUrlOf(SharedFile file) async {
  if (file.size > maxFileBytes) {
    throw const RestError(413, 'File too large');
  }
  final bytes = await file.read();
  return 'data:${mimeTypeOf(file.name)};base64,${base64Encode(bytes)}';
}

/// [file] as something to save.
Future<HttpReply> downloadReply(SharedFile file) async {
  if (file.size > maxFileBytes) {
    throw const RestError(413, 'File too large');
  }
  final name = Uri.encodeComponent(file.name);
  return HttpReply(
    200,
    headers: {
      'content-type': 'application/octet-stream',
      'content-disposition': "attachment; filename*=UTF-8''$name",
      'x-content-type-options': 'nosniff',
    },
    body: await file.read(),
  );
}

Future<HttpReply> _list(RestContext rest, GatewayRequest request) async {
  final agent = rest.agentOfRequest(request);
  final relative = workspacePath(request.requireQuery('path'));
  final files = rest.runtime.files;
  try {
    final entries = await files.list(agent.id, relative);
    return HttpReply.json({
      'entries': [
        for (final entry in entries)
          {
            'name': entry.name,
            'path': VirtualWorkspace.of(entry.path),
            'isDirectory': entry.isDirectory,
          },
      ],
    });
  } on RuntimeRefusal catch (refused) {
    if (refused.reason != RefusalReason.notFound) rethrow;
    final entry = await entryAt(files, agent.id, relative);
    return HttpReply.json({
      'entries': <Object?>[],
      'error': entry == null ? 'ENOENT' : 'ENOTDIR',
    });
  }
}

Future<HttpReply> _readText(RestContext rest, GatewayRequest request) async {
  final file = await _file(rest, request);
  if (file.size > maxFileBytes) {
    throw const RestError(413, 'File too large');
  }
  final limit = request.queryBool('full') ? maxFileBytes : _previewBytes;
  final bytes = await file.read(limit);
  return HttpReply.json({
    'binary': bytes.take(4096).contains(0),
    'byteSize': file.size,
    'exactWrites': true,
    'language': languageOf(file.name),
    'mimeType': mimeTypeOf(file.name),
    'path': file.path,
    'text': utf8.decode(bytes, allowMalformed: true),
    'truncated': file.size > limit,
  });
}

Future<HttpReply> _stat(RestContext rest, GatewayRequest request) async {
  final file = await _file(rest, request);
  final modified = file.modifiedAt?.millisecondsSinceEpoch;
  final stamp = modified == null
      ? '${sha256.convert(await file.read())}'
      : '$modified-${file.size}';
  return HttpReply.json(
    {
      'mtimeMs': modified ?? 0,
      'path': file.path,
      'size': file.size,
      'stamp': stamp,
    },
    headers: {'cache-control': 'no-store'},
  );
}

Future<HttpReply> _write(RestContext rest, GatewayRequest request) async {
  final body = await RestBody.read(request, limit: maxFileBytes);
  final relative = workspacePath(body.requireString('path'));
  final content = utf8.encode(body.requireString('content'));
  final agent = rest.agentOfRequest(request);
  final files = rest.runtime.files;
  final slash = relative.lastIndexOf('/');
  final parent = await entryAt(
    files,
    agent.id,
    slash < 0 ? '' : relative.substring(0, slash),
  );
  if (relative.isEmpty || parent == null || !parent.isDirectory) {
    throw const RestError.badRequest('The folder does not exist.');
  }
  if ((await entryAt(files, agent.id, relative))?.isDirectory ?? false) {
    throw const RestError.badRequest('Path is not a file');
  }
  await files.write(agent.id, relative, content);
  return HttpReply.json({
    'ok': true,
    'path': VirtualWorkspace.of(relative),
    'byteSize': content.length,
  });
}

Future<HttpReply> _rename(RestContext rest, GatewayRequest request) async {
  final body = await RestBody.read(request);
  final from = workspacePath(body.requireString('path'));
  final name = body.requireString('name').trim();
  if (name.isEmpty ||
      name == '.' ||
      name == '..' ||
      name.contains(RegExp(r'[/\\\x00]'))) {
    throw const RestError.badRequest('Invalid file name.');
  }
  final agent = rest.agentOfRequest(request);
  final files = rest.runtime.files;
  if (from.isEmpty || await entryAt(files, agent.id, from) == null) {
    throw const RestError.notFound('File not found');
  }
  final slash = from.lastIndexOf('/');
  final to = slash < 0 ? name : '${from.substring(0, slash + 1)}$name';
  await files.move(agent.id, from, to);
  return HttpReply.json({'ok': true, 'path': VirtualWorkspace.of(to)});
}
