import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/foundation.dart';

import '../../../app/services/app_services.dart';
import '../../../app/services/speech.dart';
import '../../../words/words.dart';

/// Writes down what the user says and puts it into the [composer]. The microphone
/// is only on while the user looks at the chat.
mixin Dictating<W extends ConsumerStatefulWidget> on ConsumerState<W> {
  FcComposerController get composer;
  ValueListenable<bool> get isLookedAt;

  /// Told whether the composer shows [dictation] in place of its buttons.
  set isDictating(bool value);

  /// Takes what was said when the composer is not there any more.
  void keepSaid(String text);

  /// How long the question for the permission may cover the app after its answer.
  static const _return = Duration(seconds: 1);

  Listening? _listening;
  StreamSubscription<String>? _hearing;
  Timer? _checking;
  bool _isStarting = false;

  /// For the composer, while it goes on.
  FcDictation? get dictation => switch (_listening) {
    final listening? => FcDictation(
      level: listening.level,
      text: listening.text.value,
      onDone: () => unawaited(listening.finish()),
      onCancel: () => unawaited(listening.cancel()),
    ),
    null => null,
  };

  @override
  void initState() {
    super.initState();
    isLookedAt.addListener(_onLook);
  }

  void _onLook() {
    if (!isLookedAt.value) unawaited(_listening?.finish());
  }

  Future<void> startDictating() async {
    if (_isStarting || _listening != null) return;
    _isStarting = true;
    final speech = ref.read(speechProvider);
    try {
      // The microphone would hear the voice of the phone.
      await speech.hush();
      final listening = await speech.listen();
      if (!mounted) return unawaited(listening.cancel());
      setState(() => _listening = listening);
      isDictating = true;
      _hearing = listening.text.changes.listen((_) => setState(() {}));
      // The user may have gone elsewhere before it was on.
      _checking = Timer(_return, _onLook);
      final said = (await listening.done).trim();
      if (said.isNotEmpty) mounted ? composer.insert(said) : keepSaid(said);
      if (listening.obstacle case final obstacle? when mounted) {
        _explain(obstacle);
      }
    } on SpeechUnavailable catch (error) {
      if (mounted) _explain(error.obstacle);
    } on Trouble catch (trouble) {
      if (mounted) showFcNotice(context, context.words.trouble(trouble));
    } finally {
      _isStarting = false;
      _checking?.cancel();
      unawaited(_hearing?.cancel());
      _hearing = null;
      if (mounted) {
        setState(() => _listening = null);
        isDictating = false;
      }
    }
  }

  void _explain(SpeechObstacle obstacle) {
    final words = context.words;
    final outside = ref.read(outsideProvider);
    final isForbidden = obstacle == SpeechObstacle.notAllowed;
    showFcNotice(
      context,
      switch (obstacle) {
        SpeechObstacle.notAllowed => words.chatNoMic,
        SpeechObstacle.unsupported => words.chatNoSpeech,
        SpeechObstacle.busy => words.chatMicBusy,
        SpeechObstacle.offline => words.chatSpeechOffline,
      },
      icon: FcIcon.micOff,
      action: isForbidden ? words.chatOpenSettings : null,
      onAction: isForbidden
          ? () => unawaited(outside.openSystemSettings())
          : null,
    );
  }

  @override
  void dispose() {
    isLookedAt.removeListener(_onLook);
    _checking?.cancel();
    unawaited(_hearing?.cancel());
    unawaited(_listening?.finish());
    super.dispose();
  }
}
