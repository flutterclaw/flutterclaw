import 'package:meta/meta.dart';

import '../api/live_text.dart';
import '../api/timeline.dart';
import 'message_texts.dart';
import 'stretch.dart';

/// Writes what the model thinks and says into a [Stretch].
abstract base class TextWriter {
  const TextWriter(this.stretch, this.file);

  final Stretch stretch;

  @protected
  final FileMaker file;

  /// The model was still writing this call when it was last heard of.
  @protected
  static bool isDraft(WorkEntry use) =>
      use is ToolStep && use.state == StepState.preparing;

  Step? get _last => stretch.steps.lastOrNull;

  /// The step that new content belongs to. [isNew] starts another one, unless
  /// the last one is still empty.
  @protected
  Step step({bool isNew = false}) {
    final last = _last;
    final wantsNew = isNew || stretch.isAtBoundary;
    stretch.isAtBoundary = false;
    if (last != null && (!wantsNew || last.isEmpty)) return last;
    // Calls that were announced and never made.
    stretch.drafts.clear();
    last?.uses.removeWhere(isDraft);
    return stretch.addStep();
  }

  /// Adds to what the model thinks. Like all methods for events, it returns
  /// whether anything changed besides a text that is being written.
  bool thoughtAdded(String piece) {
    final last = _last;
    final at = step(isNew: last != null && last.hasStartedUses);
    final thought = at.thought;
    if (thought?.live case final live?) {
      live.add(piece);
      return false;
    }
    if (thought == null && piece.trim().isEmpty) return false;
    final whole = thought == null ? piece.trimLeft() : thought.text + piece;
    at.thought = Thought(
      id: at.thoughtId,
      text: whole,
      live: LiveText(whole),
      duration: thought?.duration,
    );
    return true;
  }

  /// The whole of what the model thought.
  bool thoughtDone(String whole) {
    final text = whole.trim();
    if (text.isEmpty) return false;
    final last = _last;
    final at = step(isNew: last != null && last.hasStartedUses);
    if (at.thought?.live case final live?) {
      live.finish(text);
    } else if (at.thought?.text == text) {
      return false;
    }
    at.thought = Thought(id: at.thoughtId, text: text);
    return true;
  }

  @protected
  void endThought(Step step) {
    final thought = step.thought;
    final live = thought?.live;
    if (thought == null || live == null) return;
    final text = live.text.trim();
    live.finish(text);
    step.thought = Thought(
      id: thought.id,
      text: text,
      duration: thought.duration,
    );
  }

  /// Adds to the text that is being written. [isNewSegment] says that it is
  /// another one than before.
  bool textAdded(String piece, {required bool isNewSegment, DateTime? at}) {
    final last = _last;
    final text = last?.text;
    if (text?.live case final live?
        when !isNewSegment && last!.uses.isEmpty && !stretch.isAtBoundary) {
      live.add(piece);
      return false;
    }
    // Texts start with empty lines that belong to nothing.
    final start = piece.trimLeft();
    if (start.isEmpty) return false;
    final target = step(
      isNew: last != null && (last.hasStartedUses || text != null),
    );
    endThought(target);
    target.text = StepText(text: start, live: LiveText(start), at: at);
    return true;
  }

  /// A text that came as a whole. The turn goes on after it.
  bool interimAdded(String whole, {DateTime? at}) {
    final last = _last;
    final text = last?.text;
    // The same text, streamed before. When this phone joined in the middle of
    // it, only now it is known as a whole.
    if (text != null && !text.isInterim && !last!.hasStartedUses) {
      sealText(whole: whole, isInterim: true);
      return true;
    }
    final content = agentText(whole, anchor: '', file: file).text;
    if (content.isEmpty || text?.text == content) return false;
    final target = step(
      isNew: last != null && (last.hasStartedUses || text != null),
    );
    endThought(target);
    target.text = StepText(text: content, at: at);
    sealText(whole: whole, isInterim: true);
    return true;
  }

  /// Takes back what was thought here and is in no row, and the answer that
  /// was none. What was said on the way to it stays, as the machine keeps it.
  void forgetAnswer() {
    final stored = {...stretch.rowSteps.values};
    for (final step in stretch.steps) {
      if (stored.contains(step.id)) continue;
      step.thought?.live?.finish('');
      step.thought = null;
      final text = step.text;
      if (text == null || text.isInterim || step.uses.isNotEmpty) continue;
      text.live?.finish('');
      step.text = null;
    }
    stretch.steps.removeWhere((step) => step.isEmpty);
  }

  /// The text of the last step is complete. Without [whole] it is what arrived.
  void sealText({String? whole, bool isInterim = false}) {
    final last = _last;
    final text = last?.text;
    if (last == null || text == null) return;
    final live = text.live;
    if (live == null && whole == null) return;
    final content = agentText(
      whole ?? live!.text,
      anchor: last.textId,
      file: file,
    );
    live?.finish(content.text);
    last.text = text.copyWith(
      text: content.text,
      files: content.files,
      isWhole: true,
      isInterim: isInterim,
    );
  }

  /// The turn ends with [whole] as its last text. [wasShown] says that it is
  /// what the model said last, although the turn went on after it.
  void replyDone(
    String whole, {
    required ReplyEnd end,
    bool wasShown = false,
    DateTime? at,
    int? rowId,
    String? model,
    String? standsInFor,
    String? effort,
    String? footer,
    List<String> pictures = const [],
  }) {
    final content = agentText(whole, anchor: '', file: file);
    final hasContent = content.text.isNotEmpty || content.files.isNotEmpty;
    final before =
        stretch.replyStep ?? _lastInterim(content.text, wasShown: wasShown);
    if (!hasContent && before == null && end != ReplyEnd.stopped) return;
    final Step target;
    if (before != null) {
      target = before;
    } else {
      final last = _last;
      target = step(
        isNew: last != null && (last.hasStartedUses || last.text != null),
      );
      target.text = StepText(text: content.text, at: at);
    }
    endThought(target);
    final text = target.text!;
    // Nothing in the end means that what was streamed is all there is.
    final last = hasContent ? whole : text.live?.text ?? text.text;
    final sealed = agentText(last, anchor: target.textId, file: file);
    text.live?.finish(sealed.text);
    target.text = text.copyWith(
      text: sealed.text,
      files: sealed.files,
      isWhole: true,
      isInterim: false,
      end: end,
      rowId: rowId,
      model: model,
      standsInFor: standsInFor,
      effort: effort,
      footer: footer,
      pictures: pictures,
    );
  }

  /// The last text, when it turns out to be the reply after all. Not when tools
  /// were used since: machines store the reply once more behind them.
  Step? _lastInterim(String text, {required bool wasShown}) {
    final last = _last;
    final said = last?.text;
    return said != null && last!.uses.isEmpty && (wasShown || said.text == text)
        ? last
        : null;
  }
}
