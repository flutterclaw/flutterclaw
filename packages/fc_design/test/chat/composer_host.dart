import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

/// A composer whose messages are collected.
class ComposerHost extends StatefulWidget {
  const ComposerHost({
    required this.controller,
    this.working = false,
    this.canSteer = true,
    this.complete,
    this.onLongPaste,
    this.onPaste,
    this.canPaste,
    this.dictation,
    this.add = const [],
    super.key,
  });

  final FcComposerController controller;
  final bool working;
  final bool canSteer;
  final FcComplete? complete;
  final FcAttachment? Function(String text)? onLongPaste;
  final Future<bool> Function()? onPaste;
  final Future<bool> Function()? canPaste;
  final FcDictation? dictation;
  final List<FcAction> add;

  @override
  State<ComposerHost> createState() => ComposerHostState();
}

class ComposerHostState extends State<ComposerHost> {
  final sent = <(String, FcSendMode)>[];
  late bool working = widget.working;
  var stops = 0;
  var talks = 0;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.bottomCenter,
    child: FcComposer(
      controller: widget.controller,
      hint: 'Ask Molty anything',
      onSend: (draft, mode) => setState(() {
        sent.add((draft.text, mode));
        working = true;
      }),
      working: working,
      canSteer: widget.canSteer,
      onStop: () => setState(() {
        stops++;
        working = false;
      }),
      onTalk: () => talks++,
      onDictate: () {},
      add: widget.add,
      dictation: widget.dictation,
      pill: FcComposerPill(label: 'Sonnet 5.6', detail: 'High', onTap: () {}),
      complete: widget.complete,
      onLongPaste: widget.onLongPaste,
      onPaste: widget.onPaste,
      canPaste: widget.canPaste,
    ),
  );
}
