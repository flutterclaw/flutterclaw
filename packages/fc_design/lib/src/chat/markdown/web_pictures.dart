import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:markdown/markdown.dart' as md;

import '../../controls/button.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../strings.dart';
import 'address.dart';
import 'image.dart';
import 'scope.dart';
import 'text.dart';
import 'web_picture.dart';

/// Pictures from the web that were written one after the other.
///
/// Those that may be loaded are shown, several of them side by side. The others
/// wait together behind one card, which says where they are from.
class WebPictures extends StatelessWidget {
  const WebPictures(this.elements, {required this.style, super.key});

  final List<md.Element> elements;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final imageOf = FcWebPictures.read(context);
    if (imageOf == null) {
      return MarkdownText([
        for (final (index, element) in elements.indexed) ...[
          if (index > 0) md.Text('\n'),
          md.Element.text('a', _nameOf(context, element), {
            'href': '${webPictureAddress(element)}',
          }),
        ],
      ], style: style);
    }
    final scope = PictureScope.of(context);
    final shown = <WebPictureFile>[];
    final waiting = <WebPictureFile>[];
    for (final element in elements) {
      final address = webPictureAddress(element)!;
      (scope.mayLoad(address) ? shown : waiting).add(
        WebPictureFile(
          address: address,
          label: _nameOf(context, element),
          image: imageOf(address),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: FcSpace.x2,
      children: [
        if (shown.length == 1)
          WebPicture(shown.single, key: ValueKey(shown.single.address)),
        if (shown.length > 1) _Strip(shown),
        if (waiting.isNotEmpty) _Waiting(waiting, scope: scope),
      ],
    );
  }

  static String _nameOf(BuildContext context, md.Element element) =>
      switch (MarkdownImage.descriptionOf(element)) {
        '' => context.chatStrings.image,
        final text => text,
      };
}

/// Pictures of one height, which go on beyond the edge.
class _Strip extends StatelessWidget {
  const _Strip(this.pictures);

  final List<WebPictureFile> pictures;

  static const double _highest = 220;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: math.min(_highest, MediaQuery.sizeOf(context).height * 0.4),
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      itemCount: pictures.length,
      separatorBuilder: (_, _) => const SizedBox(width: FcSpace.x2),
      itemBuilder: (context, index) => WebPicture(
        pictures[index],
        row: pictures,
        key: ValueKey((index, pictures[index].address)),
      ),
    ),
  );
}

/// Asks before anything is loaded.
class _Waiting extends StatelessWidget {
  const _Waiting(this.pictures, {required this.scope});

  final List<WebPictureFile> pictures;
  final PictureScope scope;

  @override
  Widget build(BuildContext context) {
    final words = context.chatStrings;
    final places = {for (final picture in pictures) placeOf(picture.address)};
    return PictureCard(
      title: pictures.length == 1
          ? pictures.single.label
          : words.imagesFrom(pictures.length),
      detail: places.join(', '),
      action: scope.isWritten
          ? FcButton(
              label: scope.waiting > 1 ? words.loadImages : words.loadImage,
              kind: FcButtonKind.plain,
              size: FcButtonSize.small,
              tint: AgentTint.of(context),
              onPressed: scope.onAgree,
            )
          : null,
    );
  }
}
