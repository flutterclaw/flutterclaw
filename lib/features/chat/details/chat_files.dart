import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/services/app_services.dart';
import '../../../words/words.dart';
import '../views/file_look.dart';
import '../views/file_viewer.dart';

/// Pictures and files that were sent or made in a chat, the newest first.
class ChatFiles extends ConsumerStatefulWidget {
  const ChatFiles({required this.timeline, required this.onLink, super.key});

  final Timeline timeline;

  /// Follows a link in one of the files.
  final ValueChanged<Uri> onLink;

  @override
  ConsumerState<ChatFiles> createState() => _ChatFilesState();
}

/// All files of [timeline], each once, the newest first.
List<ChatFile> filesOf(Timeline timeline) {
  final files = <String, ChatFile>{};
  for (final item in timeline.items.reversed) {
    final found = switch (item) {
      UserMessage(:final files) || AgentReply(:final files) => files,
      Work(:final entries) => [
        for (final entry in entries)
          if (entry is ToolStep) ...entry.files,
      ],
      TodoList() ||
      AskItem() ||
      ChatFailure() ||
      ChatNotice() ||
      SideItem() => const <ChatFile>[],
    };
    for (final file in found) {
      files.putIfAbsent(file.id, () => file);
    }
  }
  return files.values.toList();
}

class _ChatFilesState extends ConsumerState<ChatFiles> {
  static const _few = 4;
  static const double _side = 32;

  var _showsAll = false;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final files = filesOf(widget.timeline);
    if (files.isEmpty) {
      return FcSection(
        header: words.chatFiles,
        footer: words.chatFilesNone,
        children: const [],
      );
    }
    // One more row is shorter than a button that shows it.
    final isCut = !_showsAll && files.length > _few + 1;
    return FcSection(
      header: words.chatFiles,
      children: [
        for (final file in isCut ? files.take(_few) : files)
          _row(words, file, files),
        if (isCut)
          FcButtonRow(
            label: words.chatFilesAll(files.length),
            onPressed: () => setState(() => _showsAll = true),
          ),
      ],
    );
  }

  /// Enough for a picture that is twice as wide as it is high.
  static int _sharp(BuildContext context) =>
      (2 * _side * MediaQuery.devicePixelRatioOf(context)).ceil();

  Widget _row(Words words, ChatFile file, List<ChatFile> all) {
    final look = attachmentOf(words, file);
    final image = look.image;
    return FcRow(
      title: look.name,
      subtitle: look.detail,
      icon: image == null ? look.kind.icon : null,
      leading: image == null
          ? null
          : ClipPath(
              clipper: ShapeBorderClipper(
                shape: context.fc.shape.rounded(FcSpace.x2),
              ),
              child: SizedBox.square(
                dimension: _side,
                child: Image(
                  image: ResizeImage(
                    image,
                    width: _sharp(context),
                    height: _sharp(context),
                    policy: ResizeImagePolicy.fit,
                  ),
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => ColoredBox(
                    color: context.colors.fill,
                    child: Center(
                      child: FcIconView(
                        look.kind.icon,
                        size: 18,
                        color: context.colors.textSecondary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
      disclosure: false,
      menu: fileActions(context, ref, file),
      onTap: () =>
          openFile(context, ref, file, among: all, onLink: widget.onLink),
    );
  }
}
