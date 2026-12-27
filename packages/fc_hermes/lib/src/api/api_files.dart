import 'package:fc_core/fc_core.dart';

import '../connection/failure.dart';
import '../http/multipart.dart';
import '../wire/values/capability.dart';
import 'api_client.dart';

/// Files of the machine the agent works on, and files for it.
final class ApiFiles {
  ApiFiles(this._client);

  final ApiClient _client;

  /// The directory new sessions start in.
  Future<String> defaultWorkspace({String? profile}) async {
    final json = await _client.object(
      'GET',
      '/api/fs/default-cwd',
      query: {'profile': profile},
    );
    return json.str('cwd') ?? '';
  }

  /// Directories first, then by name. Files with secrets are missing.
  Future<List<HermesFileEntry>> list(String path, {String? profile}) async {
    final json = await _client.object(
      'GET',
      '/api/fs/list',
      query: {'path': path, 'profile': profile},
    );
    if (json.text('error') case final String error) {
      // This endpoint reports failures with status 200.
      throw HermesApiError(
        error == 'ENOENT' ? 404 : 400,
        'The folder cannot be read ($error)',
        reason: error,
        body: json,
      );
    }
    return [
      for (final item in json.objects('entries'))
        HermesFileEntry(
          name: item.str('name') ?? '',
          path: item.str('path') ?? '',
          isDirectory: item.flag('isDirectory'),
        ),
    ];
  }

  /// A preview of a text file. The server cuts long ones.
  Future<HermesTextFile> readText(
    String path, {
    String? profile,
    String? sessionId,
    bool full = false,
  }) async {
    final json = await _client.object(
      'GET',
      '/api/fs/read-text',
      query: {
        'path': path,
        'profile': profile,
        'session_id': sessionId,
        if (full) 'full': true,
      },
    );
    return HermesTextFile(
      path: json.str('path') ?? path,
      text: json.str('text') ?? '',
      size: json.integer('byteSize') ?? 0,
      language: json.text('language'),
      mimeType: json.text('mimeType'),
      isBinary: json.flag('binary'),
      isTruncated: json.flag('truncated'),
    );
  }

  /// Size and time of a file, to notice changes cheaply.
  Future<({int size, DateTime? modifiedAt, String? stamp})> stat(
    String path, {
    String? profile,
    String? sessionId,
  }) async {
    final json = await _client.object(
      'GET',
      '/api/fs/stat',
      query: {'path': path, 'profile': profile, 'session_id': sessionId},
    );
    final milliseconds = json.number('mtimeMs');
    return (
      size: json.integer('size') ?? 0,
      modifiedAt: milliseconds == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(
              milliseconds.round(),
              isUtc: true,
            ),
      stamp: json.text('stamp'),
    );
  }

  /// Fetches a file. Its content arrives while [HermesDownload.content] is
  /// read; cancel [cancel] to stop.
  Future<HermesDownload> download(
    String path, {
    String? profile,
    String? sessionId,
    CancelToken? cancel,
  }) async {
    const endpoint = '/api/fs/download';
    final reply = await _client.transport.open(
      HttpCall(
        'GET',
        endpoint,
        query: ApiClient.queryOf({
          'path': path,
          'profile': profile,
          'session_id': sessionId,
        }),
        headers: const {'accept': '*/*'},
      ),
      cancel: cancel,
    );
    if (!reply.isOk) {
      ApiClient.check(await ApiClient.collect(reply), endpoint);
    }
    return HermesDownload(
      name: path.split(RegExp(r'[/\\]')).last,
      length: int.tryParse(reply.headers['content-length'] ?? ''),
      mimeType: reply.headers['content-type'],
      content: reply.stream ?? Stream.value(reply.body),
    );
  }

  /// Uploads an image for `HermesPrompts.submit`. Better than
  /// `HermesPrompts.attachImage` for anything large.
  Future<HermesAttachment> uploadImage({
    required String filename,
    required Stream<List<int>> content,
    required int length,
    required String mimeType,
    String? profile,
    CancelToken? cancel,
  }) => _upload(
    '/api/chat/image-upload',
    filename: filename,
    content: content,
    length: length,
    mimeType: mimeType,
    profile: profile,
    cancel: cancel,
  );

  /// Uploads a sound or a video for `HermesPrompts.submit`.
  Future<HermesAttachment> uploadMedia({
    required String filename,
    required Stream<List<int>> content,
    required int length,
    required String mimeType,
    String? profile,
    CancelToken? cancel,
  }) => _upload(
    '/api/chat/media-upload',
    filename: filename,
    content: content,
    length: length,
    mimeType: mimeType,
    profile: profile,
    cancel: cancel,
  );

  /// Uploads any other file. Pass the result to
  /// `HermesPrompts.attachUploaded`, which gives the session access to it.
  Future<HermesAttachment> uploadFile({
    required String filename,
    required Stream<List<int>> content,
    required int length,
    required String mimeType,
    String? profile,
    CancelToken? cancel,
  }) => _upload(
    '/api/chat/file-upload',
    filename: filename,
    content: content,
    length: length,
    mimeType: mimeType,
    profile: profile,
    cancel: cancel,
  );

  Future<HermesAttachment> _upload(
    String path, {
    required String filename,
    required Stream<List<int>> content,
    required int length,
    required String mimeType,
    String? profile,
    CancelToken? cancel,
  }) async {
    final reply = await _client.transport.open(
      HttpCall('POST', path, query: {'profile': ?profile}),
      upload: multipartFile(
        field: 'file',
        filename: filename,
        content: content,
        length: length,
        mimeType: mimeType,
      ),
      cancel: cancel,
    );
    final answer = await ApiClient.collect(reply);
    ApiClient.check(answer, path);
    final json = answer.jsonObject;
    final stored = json?.text('path');
    if (json == null || stored == null) {
      throw const HermesFailure(
        HermesFailureKind.protocolError,
        detail: 'The server did not say where it stored the file',
      );
    }
    return HermesAttachment(
      path: stored,
      mimeType: json.text('mime_type') ?? mimeType,
      name: json.text('name') ?? filename,
      bytes: json.integer('bytes') ?? json.integer('size') ?? length,
      stagedUpload: json['staged_upload'],
    );
  }
}

/// An entry of a directory.
final class HermesFileEntry {
  const HermesFileEntry({
    required this.name,
    required this.path,
    required this.isDirectory,
  });

  final String name;
  final String path;
  final bool isDirectory;
}

/// The beginning of a file, for a preview.
final class HermesTextFile {
  const HermesTextFile({
    required this.path,
    required this.text,
    required this.size,
    this.language,
    this.mimeType,
    this.isBinary = false,
    this.isTruncated = false,
  });

  final String path;
  final String text;

  /// Of the whole file, in bytes.
  final int size;

  /// For syntax colouring.
  final String? language;
  final String? mimeType;
  final bool isBinary;
  final bool isTruncated;
}

/// A file on its way to this device.
final class HermesDownload {
  const HermesDownload({
    required this.name,
    required this.content,
    this.length,
    this.mimeType,
  });

  final String name;

  /// Can be read once. Fails with a [HermesFailure] if the connection breaks.
  final Stream<List<int>> content;

  /// In bytes, if the server knows.
  final int? length;
  final String? mimeType;
}
