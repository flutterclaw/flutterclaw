import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../files/content_type.dart';
import '../files/workspace_files.dart';
import '../net/safe_http.dart';
import '../tool_failure.dart';
import '../tool_traits.dart';
import '../web/web_page.dart';

const int _maxBytes = 15 * 1024 * 1024;

bool isRemoteImage(String source) =>
    RegExp('^https?://', caseSensitive: false).hasMatch(source.trim());

/// What [loadImage] asks servers for to get the images at [sources].
List<WebRequest> imageRequests(Iterable<String?> sources) => [
  for (final source in sources)
    if (source != null && isRemoteImage(source))
      if (webUrlIn(source) case final address?) WebRequest(address),
];

/// The bytes of the image at [url].
Future<List<int>> fetchImage(
  SafeHttp http,
  Uri url,
  ToolContext context, {
  bool keepsToSite = false,
  Reach reach = const PublicReach(),
}) async {
  final response = await http.send(
    'GET',
    url,
    cancel: context.cancel,
    keepsToSite: keepsToSite,
    reach: reach,
    headers: const {'Accept': 'image/*'},
  );
  final body = await response.read(maxBytes: _maxBytes);
  if (!response.isOk) {
    throw ToolFailure(
      '${url.host} answered with an error (${response.status}).',
      wasExecuted: true,
    );
  }
  if (body.wasCut) {
    throw const ToolFailure('The image is too large.', wasExecuted: true);
  }
  return body.bytes;
}

/// Loads an image from the workspace or the web and stores it, so that it can
/// be shown to a model.
Future<MediaPart> loadImage(
  Kernel kernel,
  SafeHttp http,
  String source,
  ToolContext context, {
  int maxFileBytes = _maxBytes,
}) async {
  final path = source.trim();
  final List<int> bytes;
  final String name;
  if (isRemoteImage(path)) {
    final url = parseWebUrl(path);
    bytes = await fetchImage(
      http,
      url,
      context,
      keepsToSite: context.keepsToSite,
    );
    name = lastPartOf(url) ?? 'image';
  } else if (path.startsWith('data:')) {
    final data = UriData.fromUri(
      Uri.tryParse(path) ??
          (throw const ToolFailure('The data: address is broken.')),
    );
    bytes = data.contentAsBytes();
    name = 'image';
  } else {
    final files = WorkspaceFiles(context);
    final resolved = files.resolve(path);
    if (!files.exists(resolved)) {
      throw ToolFailure('${files.relative(resolved)} does not exist.');
    }
    bytes = files.read(resolved, maxBytes: maxFileBytes);
    name = files.relative(resolved).split('/').last;
  }
  final type = sniffImage(bytes);
  if (type == null) {
    throw ToolFailure(
      '$name is not an image that can be read (PNG, JPEG, GIF, WebP).',
      wasExecuted: true,
    );
  }
  final attachment = await kernel.media.import(
    Stream.value(bytes),
    name: name,
    mimeType: type,
  );
  return MediaPart(mimeType: type, blob: attachment.blob, name: name);
}
