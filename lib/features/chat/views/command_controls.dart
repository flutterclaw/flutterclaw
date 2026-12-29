import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../../app/parts/attempt.dart';
import '../../../app/services/app_services.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';

/// What the user can do about the commands an agent of this phone waits for:
/// type what one asks, or stop it.
class CommandControls extends ConsumerStatefulWidget {
  const CommandControls(this.chatId, {super.key});

  final String chatId;

  @override
  ConsumerState<CommandControls> createState() => _CommandControlsState();
}

class _CommandControlsState extends ConsumerState<CommandControls> {
  /// What is over by then does not flash a button.
  static const Duration _patience = Duration(seconds: 3);

  StreamSubscription<List<RunningCommand>>? _following;
  List<RunningCommand> _running = const [];
  late final Timer _timer;
  bool _isLong = false;

  @override
  void initState() {
    super.initState();
    _following = ref
        .read(thisPhoneProvider)
        .shellCommands
        .running(widget.chatId)
        .listen(
          (running) => setState(
            () => _running = [
              for (final command in running)
                // Those stand at the composer.
                if (!command.isOfUser) command,
            ],
          ),
          // Without the agent there is nothing to stop.
          onError: (Object _) => setState(() => _running = const []),
        );
    _timer = Timer(_patience, () => setState(() => _isLong = true));
  }

  @override
  void dispose() {
    _timer.cancel();
    unawaited(_following?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final command in _running)
        if (command.takesInput || _isLong)
          Padding(
            padding: const EdgeInsets.only(top: FcSpace.x2),
            child: CommandCard(command, key: ValueKey(command.id)),
          ),
    ],
  );
}

/// One command with the end of what it printed, a field for its input if it takes
/// some, and a button that ends it.
class CommandCard extends ConsumerStatefulWidget {
  const CommandCard(this.command, {this.lines = 8, super.key});

  final RunningCommand command;

  /// How much of the output is shown. What a command asks is at its end.
  final int lines;

  @override
  ConsumerState<CommandCard> createState() => _CommandCardState();
}

class _CommandCardState extends ConsumerState<CommandCard> {
  static final RegExp _secret = RegExp(
    r'(?:password|passphrase|passcode)[^\n]*:\s*$',
    caseSensitive: false,
  );

  final _answer = TextEditingController();

  @override
  void dispose() {
    _answer.dispose();
    super.dispose();
  }

  Future<void> _do(Future<void> Function(ShellCommands commands) deed) =>
      attempt(context, () => deed(ref.read(thisPhoneProvider).shellCommands));

  void _send() {
    final text = _answer.text;
    _answer.clear();
    unawaited(_do((commands) => commands.type(widget.command.id, '$text\n')));
  }

  String get _shown {
    final command = widget.command;
    final printed = command.output.trimRight().split('\n');
    final from = printed.length > widget.lines
        ? printed.length - widget.lines
        : 0;
    return [
      '\$ ${command.command}',
      if (command.output.isNotEmpty) ...printed.sublist(from),
    ].join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final command = widget.command;
    final stop = FcButton(
      label: words.chatCommandStop,
      icon: FcIcon.stop,
      size: FcButtonSize.small,
      kind: FcButtonKind.secondary,
      onPressed: () => unawaited(_do((commands) => commands.stop(command.id))),
    );
    return FcCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FcOutput(text: _shown, preview: null, hasHead: false),
          const SizedBox(height: FcSpace.x3),
          if (command.takesInput) ...[
            FcTextField(
              controller: _answer,
              label: words.chatCommandAnswer,
              // Whoever wrote the command knows.
              help: command.isOfUser ? null : words.chatCommandHelp,
              autocorrect: false,
              secret: _secret.hasMatch(command.output),
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _send(),
            ),
            const SizedBox(height: FcSpace.x3),
          ],
          Wrap(
            spacing: FcSpace.x2,
            runSpacing: FcSpace.x2,
            children: [
              if (command.takesInput) ...[
                FcButton(
                  label: words.chatSend,
                  size: FcButtonSize.small,
                  onPressed: _send,
                ),
                FcButton(
                  label: words.chatCommandDone,
                  size: FcButtonSize.small,
                  kind: FcButtonKind.plain,
                  onPressed: () => unawaited(
                    _do((commands) => commands.endInput(command.id)),
                  ),
                ),
              ],
              stop,
            ],
          ),
        ],
      ),
    );
  }
}
