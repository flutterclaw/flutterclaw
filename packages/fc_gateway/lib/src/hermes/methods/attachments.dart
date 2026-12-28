import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../encode/media_paths.dart';
import '../encode/uploads.dart';
import '../rest/views/file_types.dart';
import '../rest/views/shared_files.dart';
import '../rest/views/workspace_paths.dart';
import '../wire/method_table.dart';
import '../wire/params.dart';
import '../wire/refusals.dart';
import '../wire/staged_files.dart';
import 'prompt_input.dart';

/// The largest file a client can send in one message, as in the reference for
/// pictures. The messages of `/api/ws` may be a third larger, for base64.
const int maxUploadBytes = 25 << 20;

/// Files on their way into the next prompt.
void addAttachmentMethods(MethodTable table) {
  const bytes = {
    'content_base64': Param.text,
    'data': Param.text,
    'filename': Param.text,
    'ext': Param.text,
  };
  table
    ..add(
      'image.attach_bytes',
      required: {'session_id': Param.text},
      optional: bytes,
      handler: _attachImage,
    )
    ..add(
      'media.attach_bytes',
      family: MethodFamily.shared,
      required: {'session_id': Param.text},
      optional: bytes,
      handler: _attachClip,
    )
    ..add(
      'file.attach',
      family: MethodFamily.shared,
      required: {'session_id': Param.text},
      optional: {
        'path': Param.text,
        'data_url': Param.text,
        'name': Param.text,
        'staged_upload': Param.object,
      },
      handler: _attachFile,
    );
}

Uint8List _bytesOf(HermesCall call) {
  final sent = call.optText('content_base64') ?? '';
  final upload = decodeUpload(
    sent.isEmpty ? call.optText('data') ?? '' : sent,
    maxBytes: maxUploadBytes,
  );
  return upload?.bytes ?? (throw invalidParams());
}

Future<JsonMap> _attachImage(HermesCall call) async {
  final session = _open(call);
  final bytes = _bytesOf(call);
  final mimeType = imageTypeOf(bytes);
  if (mimeType == null) throw invalidParams();
  return _stage(
    call,
    session,
    bytes,
    name: call.optText('filename') ?? 'image.${imageEnding(mimeType)}',
    mimeType: mimeType,
    kind: 'image',
  );
}

Future<JsonMap> _attachClip(HermesCall call) async {
  final session = _open(call);
  final hint = (call.optText('ext') ?? '').trim().toLowerCase();
  final name = call.optText('filename') ?? '';
  final ending = hint.isEmpty
      ? endingOf(name)
      : hint.replaceFirst(RegExp(r'^\.+'), '');
  final mimeType = clipTypes[ending];
  if (mimeType == null) throw invalidParams();
  final kind = mimeType.split('/').first;
  final row = await _stage(
    call,
    session,
    _bytesOf(call),
    name: name.isEmpty ? '$kind.$ending' : name,
    mimeType: mimeType,
    kind: kind,
  );
  return {...row, 'kind': kind};
}

/// The session a file is for. Files wait on the connection, so only a client
/// that has the session open can add some.
SessionRecord _open(HermesCall call) {
  final session = call.attachedSession();
  final waiting = call.client.sessions.staged.count(session.id);
  if (!call.client.namesFiles && waiting >= StagedFiles.maxPerPrompt) {
    throw invalidParams();
  }
  return session;
}

Future<JsonMap> _stage(
  HermesCall call,
  SessionRecord session,
  Uint8List bytes, {
  required String name,
  required String mimeType,
  required String kind,
}) async {
  final file = await call.runtime.media.import(
    Stream.value(bytes),
    name: _baseName(name),
    mimeType: mimeType,
  );
  final count = call.client.namesFiles
      ? 1
      : call.client.sessions.staged.add(session.id, file);
  return {
    'attached': true,
    'path': MediaPaths.ofAttachment(file),
    'mime': mimeType,
    'name': file.name,
    'count': count,
    'remainder': '',
    'text': '[User attached $kind: ${file.name}]',
    'bytes': bytes.length,
  };
}

/// Clients also send whole paths of their own machine.
String _baseName(String name) => name.split(RegExp(r'[/\\]')).last;

/// A file of the workspace is used where it is. Anything else must come with
/// its bytes, because a client's path means nothing on the phone. Bytes that
/// came count more than a file here that happens to have the same path.
Future<JsonMap> _attachFile(HermesCall call) async {
  final session = call.attachedSession();
  if (call.has('staged_upload')) {
    throw refusal('unsupported_control', field: 'staged_upload');
  }
  final path = call.optText('path') ?? '';
  final sent = call.optText('data_url') ?? '';
  final upload = decodeUpload(sent, maxBytes: maxUploadBytes);
  if (upload == null && sent.isNotEmpty) throw invalidParams();
  final own = await _inWorkspace(call, session, path, upload?.bytes);
  if (own != null) return own;
  if (upload == null) {
    final file = await storedFile(call.runtime.media, path);
    if (file == null) throw invalidParams();
    return _fileRow(name: file.name, path: path, ref: path, uploaded: false);
  }
  final wanted = _baseName(call.optText('name') ?? '');
  final name = wanted.isEmpty ? _baseName(path) : wanted;
  final file = await call.runtime.media.import(
    Stream.value(upload.bytes),
    name: name.isEmpty ? 'attachment' : name,
    mimeType: upload.mimeType ?? mimeTypeOf(name),
  );
  final stored = MediaPaths.ofAttachment(file);
  return _fileRow(name: file.name, path: stored, ref: stored, uploaded: true);
}

/// The file of the workspace at [path], unless it is another one than [sent].
Future<JsonMap?> _inWorkspace(
  HermesCall call,
  SessionRecord session,
  String path,
  Uint8List? sent,
) async {
  if (!path.startsWith('${VirtualWorkspace.root}/')) return null;
  final relative = VirtualWorkspace.relative(path);
  if (relative == null || relative.isEmpty) return null;
  final entry = await entryAt(call.runtime.files, session.agentId, relative);
  if (entry == null || entry.isDirectory) return null;
  if (sent != null) {
    if (entry.bytes != sent.length) return null;
    final here = await call.runtime.files.read(
      session.agentId,
      relative,
      maxBytes: sent.length + 1,
    );
    for (var at = 0; at < sent.length; at++) {
      if (here[at] != sent[at]) return null;
    }
  }
  return _fileRow(
    name: entry.name,
    path: VirtualWorkspace.of(relative),
    ref: relative,
    uploaded: false,
  );
}

JsonMap _fileRow({
  required String name,
  required String path,
  required String ref,
  required bool uploaded,
}) => {
  'attached': true,
  'name': name,
  'path': path,
  'ref_path': ref,
  'ref_text': MediaPaths.reference(ref, isImage: false),
  'uploaded': uploaded,
};
