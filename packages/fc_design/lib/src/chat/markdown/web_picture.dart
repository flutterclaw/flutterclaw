import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../controls/button.dart';
import '../../controls/feedback/spinner.dart';
import '../../controls/feedback/surfaces.dart';
import '../../controls/pressable.dart';
import '../../foundation/direction.dart';
import '../../foundation/icons.dart';
import '../../foundation/large_text.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../attachments/attachment.dart';
import '../attachments/viewer.dart';
import '../quiet.dart';
import '../strings.dart';
import '../transcript/transcript.dart';
import 'address.dart';
import 'image.dart';
import 'links.dart';

/// A picture from the web that may be loaded.
@immutable
final class WebPictureFile {
  const WebPictureFile({
    required this.address,
    required this.label,
    required this.image,
  });

  final Uri address;
  final String label;
  final ImageProvider image;
}

enum _Step { loading, shown, failed }

/// Loads [picture] and shows it: by itself in its own shape, or in the height of
/// a [row]. A tap shows it on the whole screen, with the others of its row.
class WebPicture extends StatefulWidget {
  const WebPicture(this.picture, {this.row, super.key});

  final WebPictureFile picture;
  final List<WebPictureFile>? row;

  @override
  State<WebPicture> createState() => _WebPictureState();
}

class _WebPictureState extends State<WebPicture> {
  var _step = _Step.loading;
  ImageStream? _stream;
  late final _listener = ImageStreamListener(
    _onImage,
    onError: (_, _) => _become(_Step.failed),
  );

  /// Wide divided by high, once it is known.
  double? _ratio;

  Uri get _address => widget.picture.address;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_stream != null) return;
    _stream = ShownPicture.sized(
      context,
      widget.picture.image,
    ).resolve(createLocalImageConfiguration(context))..addListener(_listener);
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    super.dispose();
  }

  void _onImage(ImageInfo info, bool wasThere) {
    _ratio = info.image.width / info.image.height;
    info.dispose();
    if (wasThere) {
      _step = _Step.shown;
    } else {
      _become(_Step.shown);
    }
  }

  void _become(_Step step) {
    if (!mounted || _step == step) return;
    // What is below moves down, not what somebody reads.
    FcTranscript.keepStill(context);
    setState(() => _step = step);
  }

  void _open() {
    final row = widget.row ?? [widget.picture];
    unawaited(
      showFcPictures(
        context,
        pictures: [
          for (final one in row)
            FcAttachment(
              id: '${one.address}',
              name: one.label,
              kind: FcAttachmentKind.image,
              image: ShownPicture.sized(context, one.image),
            ),
        ],
        initial: row.indexOf(widget.picture),
      ),
    );
  }

  void _showMenu() => unawaited(showLinkMenu(context, _address));

  @override
  Widget build(BuildContext context) =>
      widget.row == null ? _alone(context) : _inRow(context);

  Widget _alone(BuildContext context) {
    final words = context.chatStrings;
    final label = widget.picture.label;
    return switch (_step) {
      _Step.shown => _Tappable(
        label: label,
        onTap: _open,
        onLongPress: _showMenu,
        child: ShownPicture(widget.picture.image, label: ''),
      ),
      _Step.loading => PictureCard(
        title: label,
        detail: placeOf(_address),
        action: const Padding(
          padding: EdgeInsetsDirectional.only(end: FcSpace.x3),
          child: FcSpinner(size: 16),
        ),
      ),
      _Step.failed => PictureCard(
        title: label,
        detail: words.missingImage,
        action: FcIconButton(
          icon: FcIcon.link,
          label: words.openLink,
          tint: quietTint(context.colors),
          onPressed: () => unawaited(openLink(context, _address, label)),
        ),
      ),
    };
  }

  Widget _inRow(BuildContext context) {
    final words = context.chatStrings;
    final colors = context.colors;
    final row = widget.row!;
    final place = words.imageOf(row.indexOf(widget.picture) + 1, row.length);
    final hasFailed = _step == _Step.failed;
    return _Tappable(
      label: [
        widget.picture.label,
        place,
        if (hasFailed) words.missingImage,
      ].join(', '),
      onTap: hasFailed ? _showMenu : _open,
      onLongPress: _showMenu,
      child: AspectRatio(
        // Very long and very wide ones are cut; the whole one is a tap away.
        aspectRatio: (_ratio ?? 1).clamp(0.6, 1.8),
        child: ClipPath(
          clipper: ShapeBorderClipper(
            shape: context.fc.shape.rounded(context.fc.shape.well),
          ),
          child: ColoredBox(
            color: colors.well,
            child: switch (_step) {
              _Step.loading => const Center(child: FcSpinner()),
              _Step.shown => Image(
                image: ShownPicture.sized(context, widget.picture.image),
                fit: BoxFit.cover,
                gaplessPlayback: true,
              ),
              _Step.failed => Center(
                child: FcIconView(FcIcon.image, color: colors.textTertiary),
              ),
            },
          ),
        ),
      ),
    );
  }
}

class _Tappable extends StatelessWidget {
  const _Tappable({
    required this.label,
    required this.onTap,
    required this.onLongPress,
    required this.child,
  });

  final String label;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    image: true,
    button: true,
    label: label,
    onTap: onTap,
    onLongPress: onLongPress,
    excludeSemantics: true,
    child: Pressable(
      onTap: onTap,
      onLongPress: onLongPress,
      builder: (context, state) => FocusRing(
        visible: state.focused,
        radius: context.fc.shape.well,
        isOnPicture: true,
        child: child,
      ),
    ),
  );
}

/// Stands for pictures that are not there.
class PictureCard extends StatelessWidget {
  const PictureCard({
    required this.title,
    required this.detail,
    this.action,
    super.key,
  });

  final String title;
  final String detail;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final action = this.action;
    // Large words need the whole width.
    final isBelow = hasLargeText(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: FcCard(
        padding: EdgeInsetsDirectional.fromSTEB(
          FcSpace.x3,
          2,
          isBelow || action == null ? FcSpace.x3 : 2,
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
                    NaturalText(
                      title,
                      maxLines: linesFor(context, 2),
                      style: fc.type.callout.copyWith(color: fc.colors.text),
                    ),
                    NaturalText(
                      detail,
                      style: fc.type.footnote.copyWith(
                        color: fc.colors.textSecondary,
                      ),
                    ),
                    if (isBelow && action != null) FlushText(child: action),
                  ],
                ),
              ),
            ),
            if (!isBelow) ?action,
          ],
        ),
      ),
    );
  }
}
