import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../../app/parts/attempt.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import 'memory_editor.dart';

/// Lets the user tell the agent called [name] something, or correct [entry].
///
/// The sheet stays open until the text is saved, so nobody has to write it
/// twice. [onTried] is called after every attempt: also one that failed can have
/// shown that the agent was faster.
Future<void> showMemorySheet(
  BuildContext context, {
  required MemoryEditor editor,
  required AgentDocument document,
  required String name,
  required VoidCallback onTried,
  String? entry,
  VoidCallback? onForget,
}) => showFcSheet(
  context,
  title: entry == null
      ? context.words.agentsRemember
      : context.words.agentsCorrect,
  scrolls: false,
  builder: (_) => _MemorySheet(
    editor: editor,
    document: document,
    name: name,
    onTried: onTried,
    entry: entry,
    onForget: onForget,
  ),
);

class _MemorySheet extends StatefulWidget {
  const _MemorySheet({
    required this.editor,
    required this.document,
    required this.name,
    required this.onTried,
    required this.entry,
    required this.onForget,
  });

  final MemoryEditor editor;
  final AgentDocument document;
  final String name;
  final VoidCallback onTried;
  final String? entry;
  final VoidCallback? onForget;

  @override
  State<_MemorySheet> createState() => _MemorySheetState();
}

class _MemorySheetState extends State<_MemorySheet> with Acting {
  late final _controller = TextEditingController(text: widget.entry);

  /// What the text is to replace. Null for something new, and as soon as it
  /// turns out that the agent has changed it.
  late String? _old = widget.entry;

  /// What there is, to know how much more fits. Null until it was read.
  Memories? _now;
  Trouble? _trouble;

  String get _text => MemoryEditor.clean(_controller.text);

  @override
  void initState() {
    super.initState();
    unawaited(_measure());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _measure() async {
    try {
      final now = await widget.editor.read(widget.document);
      if (mounted) setState(() => _now = now);
    } on Trouble {
      // Whatever is wrong is said when the text is saved.
      return;
    }
  }

  Future<void> _save() async {
    final text = _text;
    final old = _old;
    if (text == old) return Navigator.pop(context);
    Trouble? trouble;
    final isTried = await act(() async {
      try {
        await (old == null
            ? widget.editor.add(widget.document, text)
            : widget.editor.replace(widget.document, old, text));
      } on Trouble catch (error) {
        trouble = error;
      }
    });
    if (!isTried) return;
    widget.onTried();
    if (!mounted) return;
    if (trouble == null) return Navigator.pop(context);
    FcHaptics.failed();
    setState(() {
      _trouble = trouble;
      if (trouble!.kind == TroubleKind.changed) _old = null;
    });
    await _measure();
  }

  String? _errorIn(Words words, int excess) => switch (_trouble) {
    _ when excess > 0 => words.agentsMemoryTooLong(excess),
    Trouble(kind: TroubleKind.changed) => words.agentsMemoryChanged(
      widget.name,
    ),
    Trouble(kind: TroubleKind.refusedByMachine) => words.agentsMemoryRefused,
    final trouble? => words.trouble(trouble),
    null => null,
  };

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        FcSpace.x4,
        FcSpace.x2,
        FcSpace.x4,
        FcSpace.x4 + MediaQuery.paddingOf(context).bottom,
      ),
      child: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          final text = _text;
          final excess = _now == null || text.isEmpty
              ? 0
              : MemoryEditor.excess(_now!, text, old: _old);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: FcSpace.x4,
            children: [
              FcTextField(
                controller: _controller,
                hint: words.agentsRememberHint,
                error: _errorIn(words, excess),
                autofocus: true,
                lines: 3,
                maxLines: 12,
                keyboardType: TextInputType.multiline,
                textCapitalization: TextCapitalization.sentences,
                onChanged: (_) => _trouble = null,
              ),
              FcButton(
                label: words.appSave,
                size: FcButtonSize.large,
                expand: true,
                busy: isBusy(),
                onPressed: text.isEmpty || excess > 0 ? null : _save,
              ),
              if (widget.onForget case final forget?)
                FcButton(
                  label: words.agentsForget,
                  kind: FcButtonKind.plain,
                  destructive: true,
                  expand: true,
                  onPressed: () {
                    Navigator.pop(context);
                    forget();
                  },
                ),
            ],
          );
        },
      ),
    );
  }
}
