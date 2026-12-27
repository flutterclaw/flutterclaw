import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../server/request.dart';
import 'fs_routes.dart';
import 'rest_context.dart';
import 'rest_error.dart';
import 'rest_input.dart';
import 'views/file_types.dart';
import 'views/shared_files.dart';
import 'views/workspace_paths.dart';

/// What every answer says about the folder clients may see.
const Map<String, Object?> _meta = {
  'root': VirtualWorkspace.root,
  'locked_root': VirtualWorkspace.root,
  'can_change_path': false,
};

/// `/api/files`, the file browser of the web dashboard, and `/api/media`.
void addFilesRoutes(RestContext rest) {
  rest
    ..on('GET', '/api/files', (request, _) => _list(rest, request))
    ..on('GET', '/api/files/read', (request, _) async {
      final file = await _file(rest, request);
      return HttpReply.json({
        'name': file.name,
        'path': file.path,
        'size': file.size,
        'mime_type': mimeTypeOf(file.name),
        'data_url': await dataUrlOf(file),
        ..._meta,
      });
    })
    ..on('GET', '/api/files/download', (request, _) async {
      return downloadReply(await _file(rest, request));
    })
    ..on('POST', '/api/files/upload', (request, _) => _upload(rest, request))
    ..on('POST', '/api/files/mkdir', (request, _) => _mkdir(rest, request))
    ..on('DELETE', '/api/files', (request, _) => _delete(rest, request))
    ..on('GET', '/api/media', (request, _) async {
      final file = await _file(rest, request);
      if (!mimeTypeOf(file.name).startsWith(RegExp('image|audio|video'))) {
        throw const RestError(415, 'Unsupported media type');
      }
      return HttpReply.json({'data_url': await dataUrlOf(file)});
    });
}

Future<SharedFile> _file(RestContext rest, GatewayRequest request) =>
    sharedFile(
      rest.runtime,
      rest.agentOfRequest(request).id,
      request.requireQuery('path'),
    );

JsonMap _entry(FileEntry entry) => {
  'name': entry.name,
  'path': VirtualWorkspace.of(entry.path),
  'is_directory': entry.isDirectory,
  'size': entry.isDirectory ? null : entry.bytes,
  'mtime': entry.modifiedAt.epochSeconds,
  'mime_type': entry.isDirectory ? null : mimeTypeOf(entry.name),
};

Future<HttpReply> _list(RestContext rest, GatewayRequest request) async {
  final agent = rest.agentOfRequest(request);
  final relative = workspacePath(request.queryText('path') ?? '');
  final files = rest.runtime.files;
  final entry = await entryAt(files, agent.id, relative);
  if (entry == null) throw const RestError.notFound('Path not found');
  if (!entry.isDirectory) {
    throw const RestError.badRequest('Path is not a directory');
  }
  final slash = relative.lastIndexOf('/');
  return HttpReply.json({
    'path': VirtualWorkspace.of(relative),
    'parent': relative.isEmpty
        ? null
        : VirtualWorkspace.of(slash < 0 ? '' : relative.substring(0, slash)),
    'entries': [
      for (final child in await files.list(agent.id, relative)) _entry(child),
    ],
    ..._meta,
  });
}

Future<HttpReply> _upload(RestContext rest, GatewayRequest request) async {
  // Base64 is a third larger than the bytes.
  final body = await RestBody.read(request, limit: maxFileBytes * 4 ~/ 3);
  final relative = workspacePath(body.requireString('path'));
  final bytes = _bytesOf(body.requireString('data_url'));
  final agent = rest.agentOfRequest(request);
  final files = rest.runtime.files;
  final existing = await entryAt(files, agent.id, relative);
  if (relative.isEmpty || (existing?.isDirectory ?? false)) {
    throw const RestError.badRequest('Path is not a file');
  }
  if (existing != null && !(body.boolean('overwrite') ?? true)) {
    throw const RestError(409, 'A file already exists at that path');
  }
  await files.write(agent.id, relative, bytes);
  return _written(relative);
}

List<int> _bytesOf(String dataUrl) {
  final comma = dataUrl.indexOf(',');
  if (dataUrl.startsWith('data:') &&
      comma > 0 &&
      dataUrl.substring(0, comma).endsWith(';base64')) {
    try {
      return base64Decode(dataUrl.substring(comma + 1));
    } on FormatException {
      // Refused below.
    }
  }
  throw const RestError.badRequest('Invalid data URL');
}

Future<HttpReply> _mkdir(RestContext rest, GatewayRequest request) async {
  final body = await RestBody.read(request);
  final relative = workspacePath(body.requireString('path'));
  final agent = rest.agentOfRequest(request);
  await rest.runtime.files.createDirectory(agent.id, relative);
  return _written(relative);
}

/// Deleted files go to the trash of the workspace.
Future<HttpReply> _delete(RestContext rest, GatewayRequest request) async {
  final body = await RestBody.read(request);
  final relative = workspacePath(body.requireString('path'));
  if (relative.isEmpty) {
    throw const RestError.badRequest('Cannot delete the workspace');
  }
  final agent = rest.agentOfRequest(request);
  final files = rest.runtime.files;
  final entry = await entryAt(files, agent.id, relative);
  if (entry == null) throw const RestError.notFound('Path not found');
  if (entry.isDirectory &&
      !(body.boolean('recursive') ?? false) &&
      (await files.list(agent.id, relative)).isNotEmpty) {
    throw const RestError(409, 'The folder is not empty');
  }
  await files.delete(agent.id, relative);
  return _written(relative);
}

HttpReply _written(String relative) => HttpReply.json({
  'ok': true,
  'path': VirtualWorkspace.of(relative),
  ..._meta,
});
