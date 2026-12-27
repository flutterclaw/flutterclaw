import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../attachments/attachment.dart';

/// What the user has prepared and not sent yet.
@immutable
final class FcDraft {
  const FcDraft({this.text = '', this.attachments = const [], this.quote});

  final String text;
  final List<FcAttachment> attachments;

  /// The message that is answered.
  final String? quote;

  /// Nothing that could be sent. A quote alone says nothing.
  bool get isEmpty => attachments.isEmpty && text.trim().isEmpty;

  @override
  bool operator ==(Object other) =>
      other is FcDraft &&
      other.text == text &&
      other.quote == quote &&
      listEquals(other.attachments, attachments);

  @override
  int get hashCode => Object.hash(text, quote, Object.hashAll(attachments));
}

/// Holds the draft of a composer. The app keeps one per chat, or puts the draft of
/// the chat that opens into [draft].
///
/// Tells its listeners about every change, so that the app can store it.
class FcComposerController extends ChangeNotifier {
  FcComposerController({FcDraft draft = const FcDraft()})
    : _attachments = draft.attachments,
      _quote = draft.quote,
      text = TextEditingController(text: draft.text) {
    text.addListener(_onText);
    _lastText = text.text;
  }

  final TextEditingController text;
  final focusNode = FocusNode(debugLabel: 'Composer');

  List<FcAttachment> _attachments;
  String? _quote;
  late String _lastText;

  /// The caret alone changes nothing that has to be stored.
  void _onText() {
    if (text.text == _lastText) return;
    _lastText = text.text;
    notifyListeners();
  }

  FcDraft get draft =>
      FcDraft(text: text.text, attachments: _attachments, quote: _quote);

  /// Replaces everything, with the caret at the end.
  set draft(FcDraft value) {
    if (value == draft) return;
    _attachments = value.attachments;
    _quote = value.quote;
    _lastText = value.text;
    text.value = TextEditingValue(
      text: value.text,
      selection: TextSelection.collapsed(offset: value.text.length),
    );
    notifyListeners();
  }

  List<FcAttachment> get attachments => _attachments;

  set attachments(List<FcAttachment> value) {
    if (listEquals(value, _attachments)) return;
    _attachments = List.unmodifiable(value);
    notifyListeners();
  }

  String? get quote => _quote;

  set quote(String? value) {
    if (value == _quote) return;
    _quote = value;
    notifyListeners();
  }

  /// Adds [attachment], or replaces the one with the same id: with progress, or
  /// with a failure.
  void attach(FcAttachment attachment) {
    final index = _attachments.indexWhere((one) => one.id == attachment.id);
    attachments = [
      for (final (i, one) in _attachments.indexed)
        if (i == index) attachment else one,
      if (index < 0) attachment,
    ];
  }

  void detach(String id) => attachments = [
    for (final one in _attachments)
      if (one.id != id) one,
  ];

  /// Writes [words] where the caret is, in place of what is selected, with a space
  /// to its neighbors if there is none. For dictation and dropped text.
  void insert(String words) {
    final value = text.value;
    final range = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: value.text.length);
    final before = range.textBefore(value.text);
    final after = range.textAfter(value.text);
    final space = before.isEmpty || before.trimRight() != before ? '' : ' ';
    final gap = after.isEmpty || after.trimLeft() != after ? '' : ' ';
    final written = '$before$space$words$gap';
    text.value = TextEditingValue(
      text: '$written$after',
      selection: TextSelection.collapsed(offset: written.length),
    );
  }

  void clear() => draft = const FcDraft();

  /// Opens the keyboard.
  void focus() => focusNode.requestFocus();

  @override
  void dispose() {
    text.dispose();
    focusNode.dispose();
    super.dispose();
  }
}
