/// A script that a shell would reject, or that is too tangled to be judged.
final class ShellSyntaxException implements Exception {
  const ShellSyntaxException(this.message);

  final String message;

  @override
  String toString() => 'ShellSyntaxException: $message';
}

/// More than anybody writes into one command.
const int maxScriptLength = 256 * 1024;

/// One simple command as the shell would run it, quotes removed.
base class ShellCall {
  ShellCall({
    required this.words,
    required this.redirects,
    this.input,
    this.pipedFrom,
    this.isUnsure = false,
  });

  /// Program and arguments. Text the parser cannot know, such as the value of a
  /// variable, is [unknownText]; the home directory is [homeText].
  final List<String> words;
  final List<ShellRedirect> redirects;

  /// Text given with `<<` or `<<<`.
  final String? input;

  /// The command whose output this one reads.
  final ShellCall? pipedFrom;

  /// Whether it uses a variable that the script gives several values. Such a
  /// path may be another one when the script runs.
  final bool isUnsure;
}

/// Several commands whose output goes into one pipe, such as `(a; b) | c`.
/// [members] are those that write into it: of `(a | b)` only `b`.
final class ShellGroup extends ShellCall {
  ShellGroup(this.members) : super(words: const [], redirects: const []);

  final List<ShellCall> members;
}

final class ShellRedirect {
  const ShellRedirect(this.operator, this.target);

  /// Such as `>`, `>>`, `<` or `&>`.
  final String operator;
  final String target;

  bool get isWrite => operator.contains('>');
}

/// Stands for a value that is only known when the command runs.
const String unknownText = '\uE000';

/// Stands for the home directory, however it was written.
const String homeText = '\uE001';
