import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:markdown/markdown.dart' as md;

import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../strings.dart';
import 'address.dart';
import 'text.dart';

/// A picture that was written into the text.
///
/// Those from the web are [WebPictures]. A file of the agent is a link to it.
class MarkdownImage extends StatelessWidget {
  const MarkdownImage(this.element, {required this.style, super.key});

  final md.Element element;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final written = element.attributes['src'] ?? '';
    final address = pictureAddress(element);
    final described = descriptionOf(element);
    final label = described.isEmpty ? context.chatStrings.image : described;
    if (address == null) return MarkdownText([md.Text(label)], style: style);
    if (address.data case final data? when data.mimeType.startsWith('image/')) {
      return ShownPicture(_bytesOf(data), label: label);
    }
    return MarkdownText([
      md.Element.text('a', label, {'href': written}),
    ], style: style);
  }

  /// What the agent wrote about [element].
  static String descriptionOf(md.Element element) =>
      _unescape(element.attributes['alt'] ?? '').trim();

  static ImageProvider _bytesOf(UriData data) {
    try {
      return MemoryImage(data.contentAsBytes());
    } on FormatException {
      return MemoryImage(Uint8List(0));
    }
  }

  /// The parser escapes this one attribute for HTML.
  static String _unescape(String text) => text
      .replaceAll('&quot;', '"')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&amp;', '&');
}

/// A picture in its own shape, no larger than it is.
class ShownPicture extends StatelessWidget {
  const ShownPicture(this.image, {required this.label, super.key});

  final ImageProvider image;
  final String label;

  static const _highest = 360.0;

  /// Decoded no larger than the column.
  static ImageProvider sized(BuildContext context, ImageProvider image) =>
      ResizeImage(
        image,
        width: (FcSpace.column * MediaQuery.devicePixelRatioOf(context))
            .round(),
        policy: ResizeImagePolicy.fit,
      );

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(
      maxHeight: math.min(_highest, MediaQuery.sizeOf(context).height * 0.6),
    ),
    child: ClipPath(
      clipper: ShapeBorderClipper(
        shape: context.fc.shape.rounded(context.fc.shape.well),
      ),
      child: Image(
        image: sized(context, image),
        semanticLabel: label,
        fit: BoxFit.scaleDown,
        gaplessPlayback: true,
        errorBuilder: (context, _, _) => Text(
          context.chatStrings.missingImage,
          style: context.type.footnote.copyWith(
            color: context.colors.textSecondary,
          ),
        ),
      ),
    ),
  );
}
