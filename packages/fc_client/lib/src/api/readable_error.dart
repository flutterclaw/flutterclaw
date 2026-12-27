/// The part of [error] a person can read, or null when it says something only a
/// developer understands.
///
/// This phone tells why a routine failed in a sentence. Hermes and OpenClaw keep
/// what the program said, such as `RuntimeError: Error code: 401 - {…}`. Lists
/// say in their own words that it failed then, and the page of the routine still
/// has the whole text.
String? readableError(String? error) {
  final text = error?.trim().replaceFirst(_type, '') ?? '';
  if (text.isEmpty || text.contains('\n') || _technical.hasMatch(text)) {
    return null;
  }
  return text;
}

/// The class of an exception in front of its message.
final RegExp _type = RegExp(
  r'^(?:[\w.]+\.)?[A-Z]\w*(?:Error|Exception|Timeout)\s*:\s*',
);

/// Data, codes, names of the program, and anything else in one word with an
/// underscore or a call.
final RegExp _technical = RegExp(
  r'''[{}<>\[\]]|://|::|\w_\w|\w\(\)|\w(?:Error|Exception)\b|Traceback'''
  r'''|\berrno\b|\b(?:HTTP|status|code)\W{0,3}\d{3}\b|^[a-z]+ error:''',
  caseSensitive: false,
);
