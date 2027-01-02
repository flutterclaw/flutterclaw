import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../controls/button.dart';
import '../../controls/fields/text_field.dart';
import '../../controls/haptics.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../../material/soft_size.dart';
import '../markdown/direction.dart';
import '../quiet.dart';
import '../strings.dart';
import '../transcript/transcript.dart';
import 'button_row.dart';
import 'card_frame.dart';
import 'decision.dart';
import 'option_row.dart';
import 'question.dart';

/// The agent asks something.
///
/// One tap answers a single question with a single choice. Several questions are
/// answered in any order and sent together.
class FcQuestionCard extends StatefulWidget {
  const FcQuestionCard({
    required this.questions,
    required this.onAnswer,
    this.title,
    this.onSkip,
    this.onInput,
    this.state = const FcDecision.waiting(),
    this.answers = const {},
    this.expiresAt,
    this.index = 1,
    this.count = 1,
    this.onReconnect,
    this.onAskAgain,
    this.emoji,
    this.image,
    this.id,
    super.key,
  }) : assert(questions.length > 0, 'A card without a question');

  final List<FcQuestion> questions;

  /// Gets the answers by the id of the question.
  final ValueChanged<Map<String, FcAnswer>> onAnswer;

  /// "Molty has 3 questions". Defaults to the question itself if there is one.
  final String? title;

  /// Lets the agent go on without an answer.
  final VoidCallback? onSkip;

  /// Something was chosen or typed that is not sent yet.
  final VoidCallback? onInput;

  final FcDecision state;

  /// Shown when the card has been answered, also by somebody else. While it
  /// waits, what was answered already: it is chosen, and can be changed.
  final Map<String, FcAnswer> answers;

  /// Counted down in the last minute.
  final DateTime? expiresAt;

  /// Of several cards that wait, which one this is, from 1.
  final int index;
  final int count;
  final VoidCallback? onReconnect;
  final VoidCallback? onAskAgain;

  /// Of the agent, on its orb.
  final String? emoji;
  final ImageProvider? image;

  /// Unique in the conversation. Keeps what has been chosen while the card is
  /// scrolled away, and a screen reader hears once that it waits.
  final Object? id;

  /// What is chosen on the card [id] of a [transcript] and was not sent yet, by
  /// the id of the question.
  static Map<String, FcAnswer> chosenIn(
    FcTranscriptController transcript,
    Object id,
  ) => switch (transcript.memory[_key(id)]) {
    final Map<String, _Draft> drafts => {
      for (final MapEntry(key: question, value: draft) in drafts.entries)
        if (!draft.answer.isEmpty) question: draft.answer,
    },
    _ => const {},
  };

  static Object _key(Object? id) => ('answers', id);

  @override
  State<FcQuestionCard> createState() => _FcQuestionCardState();
}

/// What has been chosen and typed so far.
final class _Draft {
  final options = <String>{};
  var typing = false;
  var text = '';

  FcAnswer get answer =>
      FcAnswer(options: {...options}, text: typing ? text : null);
}

class _FcQuestionCardState extends State<FcQuestionCard> {
  late final Map<String, _Draft> _drafts;

  bool get _isOne => widget.questions.length == 1;

  @override
  void initState() {
    super.initState();
    final memory = widget.id == null ? null : FcTranscript.memoryOf(context);
    final key = FcQuestionCard._key(widget.id);
    final known = memory?[key];
    _drafts = known is Map<String, _Draft> ? known : {};
    memory?[key] = _drafts;
  }

  @override
  void didUpdateWidget(FcQuestionCard old) {
    super.didUpdateWidget(old);
    // Somebody answered a part in the meantime. What was chosen here stays.
    _drafts.removeWhere(
      (id, draft) => draft.answer.isEmpty && widget.answers.containsKey(id),
    );
  }

  _Draft _draft(FcQuestion question) => _drafts[question.id] ??= () {
    final given = widget.answers[question.id];
    return _Draft()
      ..typing = question.options.isEmpty || (given?.text ?? '').isNotEmpty
      ..text = given?.text ?? ''
      ..options.addAll(given?.options ?? const {});
  }();

  void _pick(FcQuestion question, FcQuestionOption option) {
    final draft = _draft(question);
    if (question.multiple) {
      FcHaptics.selection();
      setState(() {
        if (!draft.options.remove(option.id)) draft.options.add(option.id);
      });
      widget.onInput?.call();
      return;
    }
    setState(() {
      draft
        ..typing = false
        ..options.clear()
        ..options.add(option.id);
    });
    if (_isOne) return _send();
    FcHaptics.selection();
    widget.onInput?.call();
  }

  void _toggleOther(FcQuestion question) {
    FcTranscript.keepStill(context);
    final draft = _draft(question);
    setState(() {
      draft.typing = !draft.typing;
      if (draft.typing && !question.multiple) draft.options.clear();
    });
    widget.onInput?.call();
  }

  void _send() {
    FcHaptics.answered();
    widget.onAnswer({
      for (final question in widget.questions)
        question.id: _draft(question).answer,
    });
  }

  @override
  Widget build(BuildContext context) {
    final words = context.chatStrings;
    final first = widget.questions.first;
    return CardFrame(
      id: widget.id,
      title: widget.title ?? first.text,
      state: widget.state,
      emoji: widget.emoji,
      image: widget.image,
      index: widget.index,
      count: widget.count,
      expiresAt: widget.expiresAt,
      onReconnect: widget.onReconnect,
      onAskAgain: widget.onAskAgain,
      body: [
        if (widget.state.isOver)
          for (final question in widget.questions)
            _Settled(
              // The title of the card says it already.
              question: _isOne && widget.title == null ? null : question.text,
              answer: _spoken(question),
            )
        else
          for (final question in widget.questions) _question(context, question),
      ],
      answers: (context, enabled) {
        final drafts = widget.questions.map(_draft);
        final done = drafts.where((draft) => !draft.answer.isEmpty).length;
        final direct = _isOne && first.isOneTap && !drafts.first.typing;
        final skip = widget.onSkip;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: FcSpace.x2,
          children: [
            if (!_isOne)
              WholeWords(
                words.answered(done, widget.questions.length),
                style: context.type.footnote.copyWith(
                  color: context.colors.textSecondary,
                ),
              ),
            if (!direct || skip != null)
              ButtonRow(
                children: [
                  if (skip != null)
                    FcButton(
                      label: words.skip,
                      kind: FcButtonKind.secondary,
                      tint: quietTint(context.colors),
                      size: answerSize(context),
                      expand: true,
                      onPressed: enabled ? skip : null,
                    ),
                  if (!direct)
                    FcButton(
                      label: _isOne ? words.sendAnswer : words.sendAnswers,
                      tint: AgentTint.of(context),
                      size: answerSize(context),
                      expand: true,
                      busy: widget.state.phase == FcDecisionPhase.sending,
                      onPressed:
                          widget.state.phase == FcDecisionPhase.sending ||
                              (enabled && done == widget.questions.length)
                          ? _send
                          : null,
                    ),
                ],
              ),
          ],
        );
      },
    );
  }

  Widget _question(BuildContext context, FcQuestion question) {
    final words = context.chatStrings;
    final type = context.type;
    final colors = context.colors;
    final draft = _draft(question);
    final enabled = widget.state.phase == FcDecisionPhase.waiting;
    final sending = widget.state.phase == FcDecisionPhase.sending;
    final direct = _isOne && question.isOneTap;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!_isOne || widget.title != null)
          NaturalText(
            question.text,
            style: type.body.copyWith(color: colors.text),
          ),
        if (question.multiple)
          WholeWords(
            words.pickSeveral,
            style: type.footnote.copyWith(color: colors.textSecondary),
          ),
        const SizedBox(height: FcSpace.x2),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 6,
          children: [
            for (final option in question.options)
              OptionRow(
                label: option.label,
                detail: option.detail,
                mark: direct
                    ? OptionMark.none
                    : question.multiple
                    ? OptionMark.box
                    : OptionMark.dot,
                selected: draft.options.contains(option.id),
                busy: direct && sending && draft.options.contains(option.id),
                onTap: enabled ? () => _pick(question, option) : null,
              ),
            if (question.options.isNotEmpty && question.allowsOther)
              OptionRow(
                label: words.other,
                mark: direct
                    ? OptionMark.none
                    : question.multiple
                    ? OptionMark.box
                    : OptionMark.dot,
                selected: draft.typing,
                onTap: enabled ? () => _toggleOther(question) : null,
              ),
            SoftSize(
              child: draft.typing
                  ? _AnswerField(
                      question: question,
                      text: draft.text,
                      enabled: enabled,
                      autofocus:
                          question.options.isNotEmpty && draft.text.isEmpty,
                      onChanged: (text) {
                        setState(() => draft.text = text);
                        widget.onInput?.call();
                      },
                      onSubmitted: () {
                        if (_isOne && enabled && !draft.answer.isEmpty) _send();
                      },
                    )
                  : const SizedBox(width: double.infinity),
            ),
          ],
        ),
      ],
    );
  }

  String _spoken(FcQuestion question) {
    final answer = widget.answers[question.id] ?? _draft(question).answer;
    return [
      for (final option in question.options)
        if (answer.options.contains(option.id)) option.label,
      if (answer.text case final text? when text.isNotEmpty)
        question.secret ? '••••••••' : text,
    ].join(', ');
  }
}

class _AnswerField extends StatefulWidget {
  const _AnswerField({
    required this.question,
    required this.text,
    required this.enabled,
    required this.autofocus,
    required this.onChanged,
    required this.onSubmitted,
  });

  final FcQuestion question;
  final String text;
  final bool enabled;
  final bool autofocus;
  final ValueChanged<String> onChanged;
  final VoidCallback onSubmitted;

  @override
  State<_AnswerField> createState() => _AnswerFieldState();
}

class _AnswerFieldState extends State<_AnswerField> {
  late final _text = TextEditingController(text: widget.text);

  @override
  void didUpdateWidget(_AnswerField old) {
    super.didUpdateWidget(old);
    // Answered elsewhere while the card is open.
    if (widget.text != _text.text) _text.text = widget.text;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FcTextField(
    controller: _text,
    hint: widget.question.hint ?? context.chatStrings.otherHint,
    secret: widget.question.secret,
    pasteButton: widget.question.secret,
    autocorrect: !widget.question.secret,
    textCapitalization: widget.question.secret
        ? TextCapitalization.none
        : TextCapitalization.sentences,
    textInputAction: TextInputAction.done,
    enabled: widget.enabled,
    autofocus: widget.autofocus,
    onChanged: widget.onChanged,
    onSubmitted: (_) => widget.onSubmitted(),
  );
}

/// A question that has been answered, and the answer.
class _Settled extends StatelessWidget {
  const _Settled({required this.question, required this.answer});

  final String? question;
  final String answer;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (question case final question?)
          NaturalText(
            question,
            style: context.type.callout.copyWith(
              color: context.colors.textSecondary,
            ),
          ),
        if (answer.isNotEmpty)
          NaturalText(
            answer,
            style: context.type.body.copyWith(color: context.colors.text),
          ),
      ],
    ),
  );
}
