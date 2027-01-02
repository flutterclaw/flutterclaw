import 'package:fc_core/fc_core.dart';

import '../adapter/channel_event.dart';
import '../adapter/service_client.dart';
import 'slack_api.dart';

/// Files of incoming messages. Reading them needs the bot token, so it is only
/// sent to where Slack keeps files: apps can write any address into a message.
final class SlackFiles {
  SlackFiles(this._api, this._http, {required String apiUrl})
    : _apiUrl = Uri.parse(apiUrl);

  final SlackApi _api;
  final ServiceClient _http;
  final Uri _apiUrl;

  /// Null for files that cannot be downloaded: deleted ones, and links to
  /// other services.
  IncomingFile? file(JsonMap json) {
    final id = json.str('id');
    final mode = json.str('mode');
    if (id == null || mode == 'tombstone' || mode == 'external') return null;
    final mimeType = json.text('mimetype') ?? 'application/octet-stream';
    final url = json.str('url_private_download') ?? json.str('url_private');
    return IncomingFile(
      name: json.text('name') ?? json.text('title') ?? 'file',
      mimeType: mimeType,
      bytes: json.integer('size'),
      isVoiceNote:
          json.str('subtype') == 'slack_audio' ||
          (json.str('name') ?? '').startsWith('audio_message'),
      open: (cancel) => _open(id, url, mimeType, cancel),
    );
  }

  /// What stands for a file that [file] does not know how to get.
  static String nameOfUnreachable(JsonMap json) {
    final name = json.text('name') ?? json.text('title') ?? '?';
    final address = json.text('url_private');
    return address == null ? '[file: $name]' : '[file: $name $address]';
  }

  Stream<List<int>> _open(
    String id,
    String? known,
    String mimeType,
    CancelToken cancel,
  ) async* {
    // Files of shared channels come without an address.
    final address = _trusted(known) ?? _trusted(await _lookUp(id, cancel));
    if (address == null) {
      throw const ServiceUnreachable(
        'Slack gave no usable address for the file',
        mayHaveArrived: true,
        isLasting: true,
      );
    }
    var isFirst = true;
    await for (final chunk in _http.download(
      address,
      headers: {'authorization': 'Bearer ${_api.botToken}'},
      cancel: cancel,
    )) {
      // Without the permission Slack answers 200 with a sign-in page.
      if (isFirst && mimeType != 'text/html' && _isHtml(chunk)) {
        throw const ServiceUnreachable(
          'Slack did not hand out the file; the app needs the files:read scope',
          mayHaveArrived: true,
          isLasting: true,
        );
      }
      isFirst = false;
      yield chunk;
    }
  }

  Future<String> _lookUp(String id, CancelToken cancel) async {
    try {
      final reply = await _api.call(
        'files.info',
        arguments: {'file': id},
        cancel: cancel,
      );
      final file = reply.json.object('file');
      return file?.str('url_private_download') ??
          file?.str('url_private') ??
          '';
    } on SlackError catch (error) {
      throw ServiceUnreachable(
        error.message,
        mayHaveArrived: true,
        isLasting: !error.mayHaveArrived,
      );
    }
  }

  /// [address] when it is one of a file, on the server of the API or on one of
  /// Slack's over TLS.
  Uri? _trusted(String? address) {
    final url = address == null ? null : Uri.tryParse(address);
    if (url == null || !_isOfFile(url.path)) return null;
    final isApiHost =
        url.scheme == _apiUrl.scheme &&
        url.host == _apiUrl.host &&
        url.port == _apiUrl.port;
    final isSlack =
        url.scheme == 'https' &&
        (url.host == 'slack.com' || url.host.endsWith('.slack.com'));
    return isApiHost || isSlack ? url : null;
  }

  /// Every host of Slack also answers the methods of the Web API, which the token
  /// must not reach. Slack undoes escapes, takes a backslash for a slash and drops
  /// what follows a semicolon before it looks for dot segments.
  static bool _isOfFile(String path) {
    final segments = [
      for (final segment
          in path
              .replaceAll(RegExp(r'%2f|%5c|\\', caseSensitive: false), '/')
              .replaceAll(RegExp('%2e', caseSensitive: false), '.')
              .split('/')
              .skip(1))
        segment.split(RegExp('%3b|;', caseSensitive: false)).first,
    ];
    return const {'files-pri', 'files-tmb'}.contains(segments.firstOrNull) &&
        !segments.any(const {'.', '..'}.contains);
  }

  static bool _isHtml(List<int> chunk) {
    final start = String.fromCharCodes(chunk.take(15)).toLowerCase();
    return start.startsWith('<!doctype html') || start.startsWith('<html');
  }
}
