import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';

import '../../../words/words.dart';

/// The commands of a chat, fetched when the user begins one.
final class CommandBook {
  CommandBook(this._load);

  final Future<List<CommandOption>> Function() _load;
  Future<List<CommandOption>>? _loading;
  List<CommandOption>? _all;

  Future<List<CommandOption>> _get() async {
    if (_all case final all?) return all;
    try {
      final all = await (_loading ??= _load());
      // A machine that is not there yet has none.
      if (all.isNotEmpty) _all = all;
      return all;
    } on Trouble {
      // The user goes on writing, and the next letter asks again.
      return const [];
    } finally {
      _loading = null;
    }
  }

  /// The commands that fit [typed], which comes without its slash.
  Future<List<FcCompletion>> find(String typed, Words words) async {
    final all = [
      for (final option in await _get())
        if (option.worksHere) option,
    ];
    final wanted = typed.toLowerCase();
    bool begins(CommandOption option) => [
      option.name,
      ...option.aliases,
    ].any((name) => _bare(name).toLowerCase().startsWith(wanted));
    bool speaksOf(CommandOption option) =>
        wanted.length > 1 &&
        (option.name.toLowerCase().contains(wanted) ||
            (option.description?.toLowerCase().contains(wanted) ?? false));

    final found = [
      ...all.where(begins),
      ...all.where((option) => !begins(option) && speaksOf(option)),
    ];
    return [
      for (final isSkill in const [false, true])
        for (final option in found)
          if (option.isSkill == isSkill)
            FcCompletion(
              label: '/${_bare(option.name)}',
              insert: '/${_bare(option.name)}',
              detail: switch ((option.description, option.argumentHint)) {
                (final what?, final hint?) => words.chatCommandDetail(
                  what,
                  hint,
                ),
                (final what, final hint) => what ?? hint,
              },
              icon: isSkill ? FcIcon.skill : FcIcon.command,
              section: isSkill ? words.chatSkills : words.chatCommands,
              sends: option.argumentHint == null && !isSkill,
            ),
    ];
  }

  /// The command [line] begins with, if there is one of that name. Null for
  /// something like a path, which is said to the agent as it is.
  ///
  /// When the commands are not known, a word that looks like one is taken for it.
  /// The machine then says what is wrong, and the agent does not hear a command
  /// it cannot follow.
  Future<CommandOption?> commandOf(String line) async {
    final name = RegExp(r'^/([^\s/]+)(\s|$)').firstMatch(line)?[1];
    if (name == null) return null;
    final wanted = name.toLowerCase();
    for (final option in await _get()) {
      final names = [option.name, ...option.aliases];
      if (names.any((name) => _bare(name).toLowerCase() == wanted)) {
        return option;
      }
    }
    return _all == null ? CommandOption(name: name) : null;
  }

  static String _bare(String name) =>
      name.startsWith('/') ? name.substring(1) : name;
}
