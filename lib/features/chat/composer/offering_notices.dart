import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../../app/services/app_services.dart';
import '../../../app/services/notices.dart';
import '../../../app/state/live_watch.dart';

/// Knows when it would help to tell the user that the agent is done: when an
/// answer takes long and nobody has asked for the permission yet. Once is enough.
mixin OfferingNotices<W extends ConsumerStatefulWidget> on ConsumerState<W> {
  static const _patience = Duration(seconds: 20);

  /// Time to read the offer. One that was gone earlier is made again.
  static const _reading = Duration(seconds: 5);

  ValueListenable<bool> get isLookedAt;

  late final _wasOffered = ref
      .read(preferencesProvider)
      .flag('chatNotifyOffered', or: false);
  Timer? _waiting;
  bool _isWorking = false;

  /// Whether to offer it now.
  bool isNoticeDue = false;

  /// Whether to offer it because the agent has made a routine on this phone. Its
  /// results come while nobody looks.
  bool isNoticeDueFor(BuildContext context, {required bool routine}) =>
      routine &&
      ref.watch(noticesProvider).permission.watch(context) ==
          NoticePermission.notAsked;

  /// To be called when the agent begins and when it stops.
  void onWorking({required bool isWorking}) {
    if (isWorking == _isWorking) return;
    _isWorking = isWorking;
    _waiting?.cancel();
    isNoticeDue = false;
    if (isWorking && !_wasOffered.value) _waiting = Timer(_patience, _offer);
  }

  void _offer() {
    final permission = ref.read(noticesProvider).permission;
    if (permission.value != NoticePermission.notAsked) return;
    setState(() => isNoticeDue = true);
    _waiting = Timer(_reading, () {
      if (isLookedAt.value) _wasOffered.value = true;
    });
  }

  Future<void> askForNotices() async {
    _wasOffered.value = true;
    setState(() => isNoticeDue = false);
    await ref.read(noticesProvider).ask();
  }

  @override
  void dispose() {
    _waiting?.cancel();
    super.dispose();
  }
}
