import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../words/words.dart';
import '../services/app_lock.dart';
import '../services/app_services.dart';

/// Whether the owner of the phone agrees, if the app is locked for others. For what
/// lasts longer than the moment in which somebody else has the phone. [reason] is
/// shown by the system. Says so when it did not recognize them.
Future<bool> isOwner(
  BuildContext context,
  WidgetRef ref, {
  required String reason,
}) async {
  final words = context.words;
  final answer = await ref.read(lockProvider).confirm(reason);
  if (!context.mounted) return false;
  if (answer == NativeUnlock.yes) return true;
  if (answer != NativeUnlock.cancelled) {
    showFcNotice(
      context,
      answer == null ? words.bootLockFailed : words.bootLockRefused,
    );
  }
  return false;
}
