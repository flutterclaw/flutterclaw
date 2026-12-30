import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/loaded.dart';
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'parts/agent_file.dart';
import 'parts/file_deeds.dart';
import 'parts/file_editor.dart';
import 'parts/known_agent.dart';
import 'parts/revisions.dart';

/// A file of an agent.
class FilePage extends StatelessWidget {
  const FilePage({
    required this.machineId,
    required this.agentId,
    required this.path,
    super.key,
  });

  final String machineId;
  final String agentId;
  final String path;

  @override
  Widget build(BuildContext context) => OfAgent.own(
    machineId: machineId,
    agentId: agentId,
    builder: (context, own) => _FileView(own, path),
  );
}

/// What there is to show. Without an [entry] the file does not exist.
typedef _Content = ({FileEntry? entry, FileKind kind, Uint8List bytes});

class _FileView extends ConsumerStatefulWidget {
  const _FileView(this.own, this.path);

  final OwnAgent own;
  final String path;

  @override
  ConsumerState<_FileView> createState() => _FileViewState();
}

class _FileViewState extends ConsumerState<_FileView> {
  /// More text than anybody reads here, and few enough to be laid out at once.
  static const _mostText = 200 * 1024;
  static const _mostPicture = 30 * 1024 * 1024;

  String get _path => widget.path;

  FileEntry? _entry;
  bool _isText = false;

  /// The whole text is here, and writing it back would change nothing else.
  bool _isEditable = false;

  /// A finger scrolls, unless the user has chosen to select something.
  bool _isSelecting = false;

  /// Set while the user writes in the file.
  GlobalKey<FileEditorState>? _editor;

  Future<void> _finish() async {
    final isSaved = await _editor?.currentState?.finish() ?? true;
    if (isSaved && mounted) setState(() => _editor = null);
  }

  static bool _isUtf8(Uint8List bytes) {
    try {
      utf8.decode(bytes);
      return true;
    } on FormatException {
      return false;
    }
  }

  Future<_Content> _load() async {
    final OwnAgent(:home, :profile) = widget.own;
    final entry = (await home.files(
      profile.id,
      folderOf(_path),
    )).where((entry) => entry.path == _path && !entry.isDirectory).firstOrNull;
    var kind = FileKind.of(nameOf(_path));
    if (kind == FileKind.picture && (entry?.bytes ?? 0) > _mostPicture) {
      kind = FileKind.other;
    }
    var bytes = Uint8List(0);
    if (entry != null && (kind.isText || kind == FileKind.picture)) {
      bytes = Uint8List.fromList(
        await home.readFile(
          profile.id,
          _path,
          maxBytes: kind.isText ? _mostText : _mostPicture,
        ),
      );
      // No text has a zero in it, whatever its name says.
      if (kind.isText && bytes.take(8000).contains(0)) kind = FileKind.other;
    }
    if (mounted) {
      setState(() {
        _entry = entry;
        _isText = kind.isText && bytes.isNotEmpty;
        _isEditable =
            entry != null &&
            kind.isText &&
            bytes.length >= entry.bytes &&
            _isUtf8(bytes);
      });
    }
    return (entry: entry, kind: kind, bytes: bytes);
  }

  void _moved(String? path) {
    if (!mounted) return;
    if (path == null) return context.leave();
    FileSpot spot(String path) =>
        FileSpot(widget.own.agent.machineId, widget.own.profile.id, path);
    AppNavigator.of(context).rename(spot(_path), spot(path));
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final when = When.of(context);
    final revisions = ref.watch(agentRevisions);
    final deeds = FileDeeds(context, ref, widget.own);
    final entry = _entry;
    final kind = FileKind.of(nameOf(_path));
    return FcPage(
      title: nameOf(_path),
      subtitle: entry == null
          ? null
          : '${words.bytes(entry.bytes)} · '
                '${when.day(entry.modifiedAt)}',
      // Long lines of code use the whole width.
      maxWidth: kind == FileKind.code ? double.infinity : null,
      items: [
        if (_editor != null)
          // Nothing else can be done with a file that is being written in.
          FcBarItem(
            id: 'done',
            label: words.appDone,
            icon: FcIcon.check,
            onPressed: () => unawaited(_finish()),
          )
        else if (entry != null) ...[
          if (_isEditable)
            FcBarItem(
              id: 'edit',
              label: words.appEdit,
              icon: FcIcon.edit,
              onPressed: () => setState(() {
                _isSelecting = false;
                _editor = GlobalKey();
              }),
            ),
          FcBarItem(
            id: 'share',
            label: words.appShare,
            icon: FcIcon.share,
            onPressed: () => deeds.share(entry),
          ),
          FcBarItem(
            id: 'more',
            label: words.appMore,
            icon: FcIcon.more,
            menu: [
              if (_isText)
                FcAction(
                  label: words.agentsFileSelect,
                  icon: FcIcon.selectText,
                  onSelected: () => setState(() => _isSelecting = true),
                ),
              // Sharing has a button of its own.
              ...deeds.of(entry, onMoved: _moved).skip(1),
            ],
          ),
        ],
      ],
      slivers: [
        if (_editor case final editor?)
          FileEditor(
            key: editor,
            own: widget.own,
            path: _path,
            isCode: kind == FileKind.code,
          )
        else
          ListenableBuilder(
            listenable: revisions,
            builder: (context, _) => Loaded<_Content>.sliver(
              load: _load,
              about: (_path, revisions.of(widget.own.profile.id)),
              waiting: const FcSkeleton.text(8),
              builder: (context, content, _) => switch (content) {
                (entry: null, kind: _, bytes: _) => SliverFillRemaining(
                  hasScrollBody: false,
                  child: FcEmpty(
                    icon: FcIcon.document,
                    title: words.agentsFileGone,
                    text: words.agentsFileGoneMore(widget.own.profile.name),
                  ),
                ),
                (:final entry?, kind: FileKind.picture, :final bytes) =>
                  SliverToBoxAdapter(
                    child: _Picture(
                      entry: entry,
                      bytes: bytes,
                      onShare: () => deeds.share(entry),
                    ),
                  ),
                (:final entry?, :final kind, :final bytes) when kind.isText =>
                  _text(context, entry, kind, bytes, () => deeds.share(entry)),
                (:final entry?, :final kind, bytes: _) => SliverFillRemaining(
                  hasScrollBody: false,
                  child: FcEmpty(
                    icon: kind.icon,
                    title: words.agentsFileOther,
                    text: words.agentsFileOtherMore,
                    action: words.appShare,
                    onAction: () => deeds.share(entry),
                  ),
                ),
              },
            ),
          ),
      ],
    );
  }

  Widget _text(
    BuildContext context,
    FileEntry entry,
    FileKind kind,
    Uint8List bytes,
    VoidCallback onShare,
  ) {
    final words = context.words;
    if (bytes.isEmpty) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: FcEmpty(icon: kind.icon, title: words.agentsFileEmpty),
      );
    }
    final isWhole = bytes.length >= entry.bytes;
    var text = utf8.decode(bytes, allowMalformed: true);
    if (!isWhole) {
      // The last line may end in the middle of a letter.
      final end = text.lastIndexOf('\n');
      if (end > 0) text = text.substring(0, end);
    }
    final margin = FcWidth.of(context).margin;
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(margin, FcSpace.x3, margin, FcSpace.x8),
      sliver: SliverList.list(
        children: [
          if (!isWhole)
            Padding(
              padding: const EdgeInsets.only(bottom: FcSpace.x4),
              child: FcBanner(
                tone: FcTone.info,
                text: words.agentsFileCut(
                  words.bytes(bytes.length),
                  words.bytes(entry.bytes),
                ),
                action: words.appShare,
                onAction: onShare,
              ),
            ),
          FcSelectable(
            selecting: _isSelecting,
            onDone: () => setState(() => _isSelecting = false),
            child: switch (kind) {
              FileKind.markdown => FcMarkdown(text: text, onLink: _open),
              FileKind.code => FcCodeBlock(
                code: text,
                language: languageOf(entry.name),
              ),
              _ => NaturalText(text, style: context.type.body),
            },
          ),
        ],
      ),
    );
  }

  /// A page of the internet, or another file next to this one.
  void _open(Uri address) {
    if (address.isScheme('https') || address.isScheme('http')) {
      unawaited(
        attempt(context, () => ref.read(outsideProvider).browse(address)),
      );
    } else if (!address.hasScheme && address.path.isNotEmpty) {
      final path = p.posix.normalize(
        p.posix.join(
          folderOf(_path),
          decodedPart(address.path) ?? address.path,
        ),
      );
      if (path.startsWith('..') || path.startsWith('/')) return;
      context.open(
        FileSpot(widget.own.agent.machineId, widget.own.profile.id, path),
      );
    }
  }
}

class _Picture extends StatelessWidget {
  const _Picture({
    required this.entry,
    required this.bytes,
    required this.onShare,
  });

  final FileEntry entry;
  final Uint8List bytes;
  final VoidCallback onShare;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final margin = FcWidth.of(context).margin;
    void show() => showFcPictures(
      context,
      pictures: [
        FcAttachment(
          id: entry.path,
          name: entry.name,
          kind: FcAttachmentKind.image,
          image: MemoryImage(bytes),
        ),
      ],
      onShare: (_) => onShare(),
    );
    return Padding(
      padding: EdgeInsets.all(margin),
      child: Semantics(
        button: true,
        image: true,
        label: words.agentsFileLook(entry.name),
        onTap: show,
        child: Pressable(
          onTap: show,
          builder: (context, state) => FocusRing(
            visible: state.focused,
            radius: context.fc.shape.card,
            child: ClipRSuperellipse(
              borderRadius: BorderRadius.circular(context.fc.shape.card),
              child: LayoutBuilder(
                builder: (context, box) => Image.memory(
                  bytes,
                  excludeFromSemantics: true,
                  gaplessPlayback: true,
                  // Never larger in memory than on the screen.
                  cacheWidth:
                      (box.maxWidth * MediaQuery.devicePixelRatioOf(context))
                          .round(),
                  errorBuilder: (context, _, _) => FcEmpty(
                    icon: FcIcon.image,
                    title: words.agentsFileBroken,
                    action: words.appShare,
                    onAction: onShare,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
