import 'dart:typed_data';

import 'package:fc_phone/fc_phone.dart' show PageLoads;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// The answer to what may not be loaded, on Android.
WebResourceResponse refusal() => WebResourceResponse(
  contentType: 'text/plain',
  statusCode: 403,
  reasonPhrase: 'Refused',
  data: Uint8List(0),
);

/// What a part of a page is, on Android: by what it is asked for as, and by its
/// name where that says nothing. Null for everything else, so a script or a
/// font with a strange name is loaded.
PageLoads? kindOf(WebResourceRequest request) {
  final accept = [
    for (final MapEntry(:key, :value) in (request.headers ?? const {}).entries)
      if (key.toLowerCase() == 'accept') value,
  ].join(',');
  if (accept.startsWith('image/')) return PageLoads.images;
  if (accept.startsWith('text/css')) return PageLoads.styles;
  if (accept.contains('text/html')) return null;
  final name = request.url.path;
  final dot = name.lastIndexOf('.');
  return dot < 0 ? null : _kinds[name.substring(dot + 1).toLowerCase()];
}

const Map<PageLoads, List<String>> _endings = {
  PageLoads.scripts: ['js', 'mjs'],
  PageLoads.styles: ['css'],
  PageLoads.fonts: ['woff', 'woff2', 'ttf', 'otf', 'eot'],
  PageLoads.images: ['png', 'jpg', 'jpeg', 'gif', 'webp', 'avif', 'svg', 'ico'],
  PageLoads.media: [
    ...['mp4', 'webm', 'm4v', 'mov', 'm3u8', 'mpd', 'ts'],
    ...['mp3', 'm4a', 'ogg', 'wav'],
  ],
};

final Map<String, PageLoads> _kinds = {
  for (final MapEntry(:key, :value) in _endings.entries)
    for (final ending in value) ending: key,
};

/// The same for the rules of iOS, which know what something is.
List<ContentBlocker> blockersOf(Set<PageLoads> blocked) => [
  if (blocked.isNotEmpty)
    ContentBlocker(
      trigger: ContentBlockerTrigger(
        urlFilter: '.*',
        resourceType: [
          for (final kind in blocked)
            ...switch (kind) {
              PageLoads.images => [
                ContentBlockerTriggerResourceType.IMAGE,
                ContentBlockerTriggerResourceType.SVG_DOCUMENT,
              ],
              PageLoads.fonts => [ContentBlockerTriggerResourceType.FONT],
              PageLoads.styles => [
                ContentBlockerTriggerResourceType.STYLE_SHEET,
              ],
              PageLoads.media => [ContentBlockerTriggerResourceType.MEDIA],
              PageLoads.scripts => [ContentBlockerTriggerResourceType.SCRIPT],
            },
        ],
      ),
      action: ContentBlockerAction(type: ContentBlockerActionType.BLOCK),
    ),
];
