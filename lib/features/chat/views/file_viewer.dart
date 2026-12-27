import 'dart:async';
import 'dart:convert';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/parts/attempt.dart';
import '../../../app/parts/loaded.dart';
import '../../../app/services/app_services.dart';
import '../../../words/words.dart';
import 'file_look.dart';

/// Shows [file]: a picture on the whole screen together with the others in
/// [among], a text in a sheet, and for everything else what can be done with it.
void openFile(
  BuildContext context,
  WidgetRef ref,
  ChatFile file, {
  List<ChatFile> among = const [],
}) {
  if (attachmentKindOf(file) == FcAttachmentKind.image) {
    final pictures = [
      for (final other in among)
        if (attachmentKindOf(other) == FcAttachmentKind.image) other,
    ];
    final shown = pictures.any((other) => other.id == file.id)
        ? pictures
        : [file];
    unawaited(
      showFcPictures(
        context,
        pictures: [
          for (final picture in shown)
            attachmentOf(context.words, picture, isWhole: true),
        ],
        initial: shown.indexWhere((other) => other.id == file.id),
        onShare: (picture) => shareFile(
          context,
          ref,
          shown.firstWhere((other) => other.id == picture.id),
        ),
      ),
    );
  } else if (isReadable(file)) {
    unawaited(_showText(context, ref, file));
  } else {
    unawaited(
      showFcActions<void>(
        context,
        title: file.name,
        actions: fileActions(context, ref, file),
      ),
    );
  }
}

/// What can be done with a file besides looking at it.
List<FcAction> fileActions(
  BuildContext context,
  WidgetRef ref,
  ChatFile file,
) => [
  FcAction(
    label: context.words.appShare,
    icon: FcIcon.share,
    onSelected: () => shareFile(context, ref, file),
  ),
  FcAction(
    label: context.words.chatSaveFile,
    icon: FcIcon.download,
    onSelected: () => unawaited(_save(context, ref, file)),
  ),
];

void shareFile(BuildContext context, WidgetRef ref, ChatFile file) {
  final outside = ref.read(outsideProvider);
  unawaited(
    attempt(context, () => outside.share(files: [file], from: context)),
  );
}

Future<void> _save(BuildContext context, WidgetRef ref, ChatFile file) async {
  final outside = ref.read(outsideProvider);
  var isSaved = false;
  await attempt(context, () async => isSaved = await outside.save(file));
  if (isSaved && context.mounted) {
    showFcNotice(context, context.words.chatSaved, icon: FcIcon.check);
  }
}

Future<void> _showText(BuildContext context, WidgetRef ref, ChatFile file) =>
    showFcSheet<void>(
      context,
      title: file.name,
      initial: 0.7,
      items: [
        FcBarItem(
          id: 'share',
          label: context.words.appShare,
          icon: FcIcon.share,
          onPressed: () => shareFile(context, ref, file),
        ),
      ],
      builder: (context) => SingleChildScrollView(
        padding: const EdgeInsets.all(FcSpace.x4),
        child: Loaded<_Read>(
          load: () => _read(file),
          about: file.id,
          waiting: const FcSkeleton.text(8),
          builder: (context, read, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (read.isCut)
                Padding(
                  padding: const EdgeInsets.only(bottom: FcSpace.x3),
                  child: Text(
                    context.words.chatFileCut,
                    style: context.type.footnote.copyWith(
                      color: context.colors.textSecondary,
                    ),
                  ),
                ),
              if (file.name.toLowerCase().endsWith('.md'))
                FcMarkdown(text: read.text)
              else
                FcCodeBlock(
                  code: read.text,
                  language: languageOf(file),
                  preview: _atOnce,
                ),
            ],
          ),
        ),
      ),
    );

/// Lines that appear without a delay. "Show all" opens the others.
const _atOnce = 300;

typedef _Read = ({String text, bool isCut});

/// Not every machine tells the size of a file before it is there.
Future<_Read> _read(ChatFile file) async {
  final bytes = <int>[];
  await for (final piece in file.open()) {
    bytes.addAll(piece);
    if (bytes.length > mostReadable) break;
  }
  final isCut = bytes.length > mostReadable;
  if (isCut) bytes.length = mostReadable;
  return (text: utf8.decode(bytes, allowMalformed: true), isCut: isCut);
}
