import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show Provider;

import '../../app/parts/attempt.dart';
import '../../app/parts/loaded.dart';
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'parts/archetypes.dart';
import 'parts/changes.dart';
import 'parts/document_draft.dart';
import 'parts/known_agent.dart';
import 'parts/revisions.dart';

/// Texts that could not be saved when their page was closed. They are there again
/// when it opens.
final _unsavedProvider = Provider<Map<(String, AgentDocument), String>>(
  (ref) => {},
);

/// Who the agent is, and what it knows about the user.
class PersonalityPage extends StatelessWidget {
  const PersonalityPage({
    required this.machineId,
    required this.agentId,
    super.key,
  });

  final String machineId;
  final String agentId;

  @override
  Widget build(BuildContext context) => OfAgent.own(
    machineId: machineId,
    agentId: agentId,
    builder: (context, own) => _PersonalityView(own),
  );
}

class _PersonalityView extends ConsumerStatefulWidget {
  const _PersonalityView(this.own);

  final OwnAgent own;

  @override
  ConsumerState<_PersonalityView> createState() => _PersonalityViewState();
}

/// One of the texts of the page.
final class _Text {
  _Text(PhoneAgents home, String agentId, AgentDocument document)
    : draft = DocumentDraft(home, agentId, document);

  final DocumentDraft draft;
  final controller = TextEditingController();
  final focus = FocusNode();

  void show(String text) => controller.text = text;

  void dispose() {
    controller.dispose();
    focus.dispose();
  }
}

class _PersonalityViewState extends ConsumerState<_PersonalityView>
    with WidgetsBindingObserver {
  late final Map<AgentDocument, _Text> _texts = {
    for (final document in const [
      AgentDocument.soul,
      AgentDocument.instructions,
    ])
      document: _Text(widget.own.home, _agentId, document),
  };
  late final Map<(String, AgentDocument), String> _unsaved = ref.read(
    _unsavedProvider,
  );
  late final StreamSubscription<String> _changes;
  late final AgentRevisions _revisions = ref.read(agentRevisions);
  late BuildContext _after;
  AgentDocument _shown = AgentDocument.soul;
  bool _isLoaded = false;

  String get _agentId => widget.own.profile.id;
  _Text get _text => _texts[_shown]!;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Read now, because they are needed when the page is gone.
    _unsaved;
    _revisions;
    _changes = widget.own.home.changed
        .where((id) => id == _agentId)
        .listen((_) => unawaited(_look()));
    for (final text in _texts.values) {
      text.focus.addListener(_onFocus);
      text.controller.addListener(_onText);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _after = lastingContext(context);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_changes.cancel());
    if (_isLoaded) unawaited(_leave());
    for (final text in _texts.values) {
      text.dispose();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The system may end the app without telling anybody.
    if (state == AppLifecycleState.paused && _isLoaded) {
      for (final text in _texts.values) {
        unawaited(_save(text.draft, text.controller.text));
      }
    }
  }

  void _onFocus() => setState(() {});

  bool _wasEmpty = true;

  /// The starting points come and go with the text.
  void _onText() {
    final isEmpty = _text.controller.text.trim().isEmpty;
    if (isEmpty != _wasEmpty) setState(() => _wasEmpty = isEmpty);
  }

  Future<void> _load() async {
    for (final MapEntry(key: document, value: text) in _texts.entries) {
      final saved = await text.draft.load();
      if (!mounted) return;
      text.show(_unsaved.remove((_agentId, document)) ?? saved);
    }
    _wasEmpty = _text.controller.text.trim().isEmpty;
    _isLoaded = true;
  }

  /// The agent has changed something about itself.
  Future<void> _look() async {
    if (!_isLoaded) return;
    for (final text in _texts.values) {
      try {
        final other = await text.draft.look(text.controller.text);
        if (!mounted) return;
        if (other != null) text.show(other);
      } on Trouble {
        // Whatever is wrong is said when the text is saved.
        continue;
      }
    }
    setState(() {});
  }

  /// Completes with whether it worked. If not, the text is kept for the next
  /// time.
  Future<bool> _save(DocumentDraft draft, String text) async {
    final key = (draft.agentId, draft.document);
    try {
      await draft.save(text);
      _unsaved.remove(key);
      return true;
    } on Trouble {
      _unsaved[key] = text;
      return false;
    }
  }

  /// Saves what was written, and says so on the page below.
  Future<void> _leave() async {
    final after = _after;
    final name = widget.own.profile.name;
    final agentId = _agentId;
    final texts = [
      for (final text in _texts.values)
        (draft: text.draft, text: text.controller.text),
    ];
    var hasFailed = false;
    for (final (:draft, :text) in texts) {
      if (!await _save(draft, text)) hasFailed = true;
    }
    // Some of it may have been saved before, when the app was put away.
    final saved = [
      for (final (:draft, text: _) in texts)
        if (draft.hasSaved) draft,
    ];
    if (saved.isNotEmpty) _revisions.touch(agentId);
    if (!after.mounted) return;
    final words = after.words;
    if (hasFailed) {
      FcHaptics.failed();
      showFcNotice(after, words.agentsTextNotSaved, icon: FcIcon.warning);
    } else if (saved.isNotEmpty) {
      showFcNotice(
        after,
        saved.any((draft) => draft.hasReplaced)
            ? words.agentsTextReplaced(name)
            : words.agentsTextSaved,
        icon: FcIcon.check,
        action: words.appUndo,
        onAction: () => attempt(after, () async {
          for (final draft in saved) {
            await draft.undo();
          }
          _revisions.touch(agentId);
        }),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final name = widget.own.profile.name;
    return FcPage(
      title: words.agentsPersonality,
      maxWidth: FcSpace.column,
      items: [
        if (context.fc.isApple && _text.focus.hasFocus)
          FcBarItem(
            id: 'done',
            label: words.appDone,
            icon: FcIcon.check,
            onPressed: () => FocusScope.of(context).unfocus(),
          ),
      ],
      slivers: [
        Loaded<void>.sliver(
          load: _load,
          waiting: const FcSkeleton.text(6),
          builder: (context, _, _) => SliverPadding(
            padding: EdgeInsets.symmetric(
              horizontal: FcWidth.of(context).margin,
            ),
            sliver: SliverList.list(
              children: [
                const SizedBox(height: FcSpace.x3),
                FcChoice(
                  label: words.agentsPersonality,
                  options: {
                    AgentDocument.soul: words.agentsSoul,
                    AgentDocument.instructions: words.agentsInstructions,
                  },
                  value: _shown,
                  onChanged: (document) => setState(() {
                    _shown = document;
                    _wasEmpty = _text.controller.text.trim().isEmpty;
                  }),
                ),
                const SizedBox(height: FcSpace.x4),
                if (_text.draft.theirs != null) ...[
                  _Conflict(
                    name: name,
                    onTake: () =>
                        setState(() => _text.show(_text.draft.takeTheirs())),
                    onKeep: () => setState(_text.draft.keepMine),
                  ),
                  const SizedBox(height: FcSpace.x4),
                ],
                FcTextField(
                  key: ValueKey(_shown),
                  controller: _text.controller,
                  focusNode: _text.focus,
                  hint: _shown == AgentDocument.soul
                      ? words.agentsSoulHint(name)
                      : words.agentsInstructionsHint,
                  help: _shown == AgentDocument.soul
                      ? words.agentsSoulMore(name)
                      : words.agentsInstructionsMore(name),
                  lines: _shown == AgentDocument.soul && _wasEmpty ? 6 : 16,
                  // The page scrolls, not the text inside of it.
                  maxLines: 2000,
                  keyboardType: TextInputType.multiline,
                  textCapitalization: TextCapitalization.sentences,
                ),
                if (_shown == AgentDocument.soul && _wasEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.only(
                      top: FcSpace.x6,
                      bottom: FcSpace.x3,
                    ),
                    child: Semantics(
                      header: true,
                      child: Text(
                        words.agentsStartFrom,
                        style: context.type.heading,
                      ),
                    ),
                  ),
                  ArchetypeGrid(
                    onChosen: (type) =>
                        _text.show(words.personality(type, name)),
                  ),
                ],
                const SizedBox(height: FcSpace.x8),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Both have written: whose text stays?
class _Conflict extends StatelessWidget {
  const _Conflict({
    required this.name,
    required this.onTake,
    required this.onKeep,
  });

  final String name;
  final VoidCallback onTake;
  final VoidCallback onKeep;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return FcCard(
      tone: FcTone.info,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(words.agentsConflict(name)),
          const SizedBox(height: FcSpace.x3),
          Wrap(
            spacing: FcSpace.x2,
            runSpacing: FcSpace.x2,
            children: [
              FcButton(
                label: words.agentsConflictMine,
                size: FcButtonSize.small,
                kind: FcButtonKind.secondary,
                onPressed: onKeep,
              ),
              FcButton(
                label: words.agentsConflictTheirs(name),
                size: FcButtonSize.small,
                kind: FcButtonKind.plain,
                onPressed: onTake,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
