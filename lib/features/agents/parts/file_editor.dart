import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show Provider;

import '../../../app/parts/attempt.dart';
import '../../../app/parts/loaded.dart';
import '../../../app/services/app_services.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import 'changes.dart';
import 'conflict_card.dart';
import 'document_draft.dart';
import 'known_agent.dart';
import 'revisions.dart';

/// Texts that could not be saved when their page was closed. They are there again
/// when the file is edited the next time.
final _unsavedProvider = Provider<Map<(String, String), String>>((ref) => {});

/// A text file of an agent to write in, as a sliver. What was written is saved
/// when the user is done, leaves the page or puts the app away, and can be taken
/// back.
///
/// The agent can write in the file at the same time. The user is then asked
/// whose text stays.
class FileEditor extends ConsumerStatefulWidget {
  const FileEditor({
    required this.own,
    required this.path,
    required this.isCode,
    super.key,
  });

  final OwnAgent own;
  final String path;

  /// Written from left to right, and nothing corrects it.
  final bool isCode;

  @override
  ConsumerState<FileEditor> createState() => FileEditorState();
}

class FileEditorState extends ConsumerState<FileEditor>
    with WidgetsBindingObserver {
  /// The page scrolls, not the text inside of it.
  static const _mostLines = 10000;

  late final FileDraft _draft = FileDraft(
    widget.own.home,
    _agentId,
    widget.path,
  );
  final _text = TextEditingController();
  ScrollPosition? _scroll;
  late final Map<(String, String), String> _unsaved = ref.read(
    _unsavedProvider,
  );
  late final AgentRevisions _revisions = ref.read(agentRevisions);
  late BuildContext _after;
  bool _isLoaded = false;

  String get _agentId => widget.own.profile.id;
  (String, String) get _key => (_agentId, widget.path);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Read now, because they are needed when the page is gone.
    _unsaved;
    _revisions;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _after = lastingContext(context);
    _scroll = Scrollable.maybeOf(context)?.position;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_isLoaded) unawaited(_leave(_text.text, _after));
    _text.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_isLoaded) return;
    // The system may end the app without telling anybody.
    if (state == AppLifecycleState.paused) unawaited(_saveUnlessBoth());
    if (state == AppLifecycleState.resumed) unawaited(_look());
  }

  Future<void> _load() async {
    final saved = await _draft.load();
    if (!mounted) return;
    _text.text = _unsaved.remove(_key) ?? saved;
    _isLoaded = true;
  }

  /// Whether the agent has written meanwhile, so that there is something to
  /// decide. Shows its text if the user has not written anything.
  Future<bool> _look() async {
    final other = await _draft.look(_text.text);
    if (!mounted) return false;
    setState(() {
      if (other != null) _text.text = other;
    });
    return _draft.theirs != null;
  }

  /// Saves what was written. Completes with false when the user has to decide
  /// something first, or when it did not work.
  Future<bool> finish() async {
    if (!_isLoaded) return true;
    try {
      if (await _look()) {
        _showConflict();
        return false;
      }
      await _draft.save(_text.text);
      return true;
    } on Trouble {
      if (mounted) {
        FcHaptics.failed();
        showFcNotice(
          context,
          context.words.agentsTextNotSaved,
          icon: FcIcon.warning,
        );
      }
      return false;
    }
  }

  /// The question stands above the text, maybe out of sight.
  void _showConflict() {
    if (!mounted) return;
    FcHaptics.failed();
    announceOnApple(
      context,
      context.words.agentsConflict(widget.own.profile.name),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // It is the first thing on the page. To make only the card visible would
      // leave it under the bar.
      if (mounted) _scroll?.jumpTo(_scroll!.minScrollExtent);
    });
  }

  /// What the agent wrote is not replaced while nobody looks.
  Future<void> _saveUnlessBoth() async {
    final text = _text.text;
    try {
      if (!await _look()) await _draft.save(text);
    } on Trouble {
      // Said when the user is done.
    }
  }

  /// Saves what was written, and says so on the page below.
  Future<void> _leave(String text, BuildContext after) async {
    final key = _key;
    final name = widget.own.profile.name;
    var hasFailed = false;
    try {
      await _draft.save(text);
      _unsaved.remove(key);
    } on Trouble {
      hasFailed = true;
      _unsaved[key] = text;
    }
    // Some of it may have been saved before, when the app was put away.
    final hasSaved = _draft.hasSaved;
    if (hasSaved) _revisions.touch(key.$1);
    if (!after.mounted) return;
    final words = after.words;
    if (hasFailed) {
      FcHaptics.failed();
      showFcNotice(after, words.agentsTextNotSaved, icon: FcIcon.warning);
    } else if (hasSaved) {
      showFcNotice(
        after,
        _draft.hasReplaced
            ? words.agentsTextReplaced(name)
            : words.agentsTextSaved,
        icon: FcIcon.check,
        action: words.appUndo,
        onAction: () => attempt(after, () async {
          await _draft.undo();
          _revisions.touch(key.$1);
        }),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Loaded<void>.sliver(
    load: _load,
    waiting: const FcSkeleton.text(8),
    builder: (context, _, _) => SliverPadding(
      padding: EdgeInsets.fromLTRB(
        FcWidth.of(context).margin,
        FcSpace.x3,
        FcWidth.of(context).margin,
        FcSpace.x8,
      ),
      sliver: SliverList.list(
        children: [
          if (_draft.theirs != null) ...[
            ConflictCard(
              name: widget.own.profile.name,
              onTake: () => setState(() => _text.text = _draft.takeTheirs()),
              onKeep: () => setState(_draft.keepMine),
            ),
            const SizedBox(height: FcSpace.x4),
          ],
          FcTextField(
            controller: _text,
            lines: 12,
            maxLines: _mostLines,
            keyboardType: TextInputType.multiline,
            autocorrect: !widget.isCode,
            textCapitalization: widget.isCode
                ? TextCapitalization.none
                : TextCapitalization.sentences,
          ),
        ],
      ),
    ),
  );
}
