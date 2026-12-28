import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/parts/attempt.dart';
import '../../../app/parts/code_to_scan.dart';
import '../../../app/parts/loaded.dart';
import '../../../app/parts/owner.dart';
import '../../../app/parts/steps.dart';
import '../../../app/services/app_services.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import 'guide_frame.dart';

/// The OpenClaw app on another phone or tablet: a code that works once, for ten
/// minutes.
class OpenClawGuide extends ConsumerStatefulWidget {
  const OpenClawGuide({super.key});

  @override
  ConsumerState<OpenClawGuide> createState() => _OpenClawGuideState();
}

class _OpenClawGuideState extends ConsumerState<OpenClawGuide> {
  /// Counts the codes, so that the answer to an old one is ignored.
  int _turn = 0;
  SetupCodeView? _code;
  Trouble? _trouble;

  /// The phone did not recognize its owner.
  bool _isRefused = false;
  ClientRecord? _newcomer;
  Timer? _second;

  @override
  void initState() {
    super.initState();
    // The words are there after the first frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_make());
    });
  }

  @override
  void dispose() {
    _second?.cancel();
    super.dispose();
  }

  Duration get _left =>
      _code?.expiresAt.difference(ref.read(nowProvider)()) ?? Duration.zero;

  Future<void> _make() async {
    final turn = ++_turn;
    _second?.cancel();
    setState(() {
      _code = null;
      _trouble = null;
      _isRefused = false;
    });
    final reason = context.words.appOwnerKey;
    final isAllowed = await isOwner(context, ref, reason: reason);
    if (!mounted || turn != _turn) return;
    if (!isAllowed) return setState(() => _isRefused = true);
    final SetupCodeView code;
    try {
      code = await ref.read(thisPhoneProvider).connections.createSetupCode();
    } on Exception catch (error, trace) {
      if (!mounted || turn != _turn) return;
      setState(() => _trouble = troubleOf(error, trace));
      return;
    }
    if (!mounted || turn != _turn) return;
    setState(() => _code = code);
    _second = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_left <= Duration.zero) timer.cancel();
      setState(() {});
    });
    unawaited(_waitFor(code, turn));
  }

  Future<void> _waitFor(SetupCodeView code, int turn) async {
    final ClientRecord client;
    try {
      client = await code.used;
    } on Exception {
      // Nobody used it. The page says when it is too old.
      return;
    }
    if (!mounted || turn != _turn) return;
    _second?.cancel();
    FcHaptics.finished();
    setState(() => _newcomer = client);
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    if (_newcomer case final client?) return GotIn(client.label);
    if (_trouble case final trouble?) {
      return TroubleView(trouble, onRetry: _make);
    }
    final code = _code;
    final left = _left;
    final isOver = code != null && left <= Duration.zero;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WholeWords(
          words.phoneOpenClawHow,
          style: context.type.body.copyWith(color: context.colors.text),
        ),
        const SizedBox(height: FcSpace.x5),
        Center(
          child: SizedBox.square(
            dimension: _size,
            child: code == null && !_isRefused
                ? const Center(child: FcSpinner(size: 32))
                : code == null || isOver
                ? FcWell(
                    child: Center(
                      child: FcButton(
                        label: words.phoneNewCode,
                        icon: FcIcon.retry,
                        onPressed: _make,
                      ),
                    ),
                  )
                : CodeToScan(
                    code.text,
                    label: words.phoneSetupCodeLabel,
                    size: _size,
                  ),
          ),
        ),
        const SizedBox(height: FcSpace.x3),
        WholeWords(
          code == null
              ? ''
              : isOver
              ? words.phoneCodeOver
              : words.phoneCodeLeft(words.duration(left)),
          textAlign: TextAlign.center,
          style: context.type.callout.copyWith(
            color: context.colors.textSecondary,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        if (code != null && !isOver) ...[
          const SizedBox(height: FcSpace.x5),
          CopyLine(code.text, label: words.phoneSetupCode, isSecret: true),
          const SizedBox(height: FcSpace.x3),
          WholeWords(
            words.phoneSetupCodeWhy,
            style: context.type.footnote.copyWith(
              color: context.colors.textSecondary,
            ),
          ),
        ],
      ],
    );
  }

  static const double _size = 240;
}
