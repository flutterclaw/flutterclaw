import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:markdown/markdown.dart' as md;

import '../../controls/button.dart';
import '../../controls/feedback/surfaces.dart';
import '../../foundation/icons.dart';
import '../../foundation/large_text.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../quiet.dart';
import '../strings.dart';
import '../transcript/transcript.dart';
import 'address.dart';
import 'heal.dart';
import 'links.dart';
import 'text.dart';

/// A picture that was written into the text.
///
/// One from the internet waits for a tap: loading it would tell its site who
/// reads here, and when. A file of the agent is a link to it.
class MarkdownImage extends StatelessWidget {
  const MarkdownImage(this.element, {required this.style, super.key});

  final md.Element element;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final written = element.attributes['src'] ?? '';
    final address = written == pendingLink ? null : addressOf(written);
    final described = _unescape(element.attributes['alt'] ?? '').trim();
    final label = described.isEmpty ? context.chatStrings.image : described;
    if (address == null) return MarkdownText([md.Text(label)], style: style);
    if (address.isScheme('http') || address.isScheme('https')) {
      return _WebPicture(address, label: label, key: ValueKey(address));
    }
    if (address.data case final data? when data.mimeType.startsWith('image/')) {
      return _Shown(_bytesOf(data), label: label);
    }
    return MarkdownText([
      md.Element.text('a', label, {'href': written}),
    ], style: style);
  }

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

enum _Step { waiting, loading, shown, failed }

class _WebPicture extends StatefulWidget {
  const _WebPicture(this.address, {required this.label, super.key});

  final Uri address;
  final String label;

  @override
  State<_WebPicture> createState() => _WebPictureState();
}

class _WebPictureState extends State<_WebPicture> {
  late var _step = FcTranscript.memoryOf(context)?[_key] == true
      ? _Step.shown
      : _Step.waiting;

  Object get _key => ('picture', widget.address);
  ImageProvider get _image => NetworkImage('${widget.address}');

  Future<void> _load() async {
    if (_step == _Step.loading) return;
    setState(() => _step = _Step.loading);
    var hasFailed = false;
    await precacheImage(
      _Shown.sized(context, _image),
      context,
      onError: (_, _) => hasFailed = true,
    );
    if (!mounted) return;
    FcTranscript.keepStill(context);
    FcTranscript.memoryOf(context)?[_key] = !hasFailed;
    setState(() => _step = hasFailed ? _Step.failed : _Step.shown);
  }

  @override
  Widget build(BuildContext context) {
    if (_step == _Step.shown) {
      return GestureDetector(
        onLongPress: () => unawaited(showLinkMenu(context, widget.address)),
        child: _Shown(_image, label: widget.label),
      );
    }
    final fc = context.fc;
    final words = context.chatStrings;
    final quiet = fc.type.footnote.copyWith(color: fc.colors.textSecondary);
    final button = _step == _Step.failed
        ? FcIconButton(
            icon: FcIcon.link,
            label: words.openLink,
            tint: quietTint(fc.colors),
            onPressed: () =>
                unawaited(openLink(context, widget.address, widget.label)),
          )
        : FcButton(
            label: words.loadImage,
            kind: FcButtonKind.plain,
            size: FcButtonSize.small,
            tint: AgentTint.of(context),
            busy: _step == _Step.loading,
            onPressed: _load,
          );
    // Large words need the whole width.
    final isBelow = hasLargeText(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: FcCard(
        padding: EdgeInsetsDirectional.fromSTEB(
          FcSpace.x3,
          2,
          isBelow ? FcSpace.x3 : 2,
          2,
        ),
        child: Row(
          spacing: FcSpace.x3,
          children: [
            FcIconView(
              FcIcon.image,
              size: symbolSize(context, 20),
              color: fc.colors.textSecondary,
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: FcSpace.x2),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.label,
                      maxLines: linesFor(context, 2),
                      overflow: TextOverflow.ellipsis,
                      style: fc.type.callout.copyWith(color: fc.colors.text),
                    ),
                    Text(
                      _step == _Step.failed
                          ? words.missingImage
                          : placeOf(widget.address),
                      style: quiet,
                    ),
                    if (isBelow) FlushText(child: button),
                  ],
                ),
              ),
            ),
            if (!isBelow) button,
          ],
        ),
      ),
    );
  }
}

/// A picture in its own shape, no larger than it is.
class _Shown extends StatelessWidget {
  const _Shown(this.image, {required this.label});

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
