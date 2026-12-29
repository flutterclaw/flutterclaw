import '../kernel/kernel.dart';
import '../store/message_store.dart';
import '../tools/policy/session_state.dart'
    show showsSecondHandText, showsUntrustedText;
import 'texts.dart';

/// Which pictures from the web that [text], an answer in the session
/// [sessionId], shows may be loaded without asking.
///
/// Loading one tells its site whatever is in the address. When a page or a
/// message has told the agent what to write, that can be something private. So
/// these are all pictures as long as the agent has read nothing from outside,
/// and after that those it found in a search or on a page and did not make up.
List<String> safePictures(Kernel kernel, String sessionId, String text) {
  final shown = _picturesIn(text);
  if (shown.isEmpty) return const [];
  if (!showsUntrustedText(kernel, sessionId) &&
      !showsSecondHandText(kernel, sessionId)) {
    return shown;
  }
  final messages = kernel.store.messages;
  return [
    for (final address in shown)
      if (messages.hasFound(sessionId, address, tools: _finders)) address,
  ];
}

/// [draft] with what [safePictures] says about it.
MessageDraft withSafePictures(
  Kernel kernel,
  String sessionId,
  MessageDraft draft,
) {
  if (draft.role != 'assistant' || draft.displayKind == DisplayKind.hidden) {
    return draft;
  }
  final safe = safePictures(kernel, sessionId, draft.text);
  return safe.isEmpty
      ? draft
      : draft.withDisplayData({MessageStore.picturesKey: safe});
}

/// Tools that show what is on the web as it is there.
const Set<String> _finders = {
  'web_search',
  'web_extract',
  'browser_navigate',
  'browser_snapshot',
  'browser_scroll',
  'browser_back',
};

/// The addresses in `![…](…)`, and those that `![…][name]` can lead to.
List<String> _picturesIn(String text) {
  if (!text.contains('![')) return const [];
  return {
    for (final match in _picture.allMatches(text)) match[1]!,
    for (final match in _definition.allMatches(text)) match[1]!,
  }.toList();
}

/// One pair of parentheses in an address belongs to it.
const String _address = r'(https?://(?:[^\s()<>]|\([^\s()<>]*\))+)';
final RegExp _picture = RegExp(
  r'!\[(?:[^\[\]]|\[[^\[\]]*\])*\]\(\s*<?' + _address,
  caseSensitive: false,
);
final RegExp _definition = RegExp(
  r'^ {0,3}\[[^\]\n]+\]:\s*<?' + _address,
  caseSensitive: false,
  multiLine: true,
);
