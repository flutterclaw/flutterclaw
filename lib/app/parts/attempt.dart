import 'package:fc_client/fc_client.dart' show Trouble, TroubleKind;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderScope;

import '../../words/words.dart';
import '../services/app_services.dart';

/// Does what the user asked for, and says so if it goes wrong. Completes with
/// whether it worked.
///
/// [done] is said afterwards. Leave it out when the result is there to see.
/// [say] words a trouble where the general words do not fit, such as for a
/// company instead of a machine.
Future<bool> attempt(
  BuildContext context,
  Future<void> Function() action, {
  String? done,
  String Function(Trouble trouble)? say,
}) async {
  try {
    await action();
  } on Exception catch (error, trace) {
    final trouble = troubleOf(error, trace);
    if (context.mounted) {
      FcHaptics.failed();
      showFcNotice(context, (say ?? context.words.trouble)(trouble));
    }
    return false;
  }
  if (done != null && context.mounted) showFcNotice(context, done);
  return true;
}

/// A context that is still there after the page at [context] was closed, for
/// what has to be said about it then.
BuildContext lastingContext(BuildContext context) =>
    Navigator.of(context).context;

/// What the user can be told about [error]. Anything but a [Trouble] is a mistake
/// of this app, which goes to the log as well.
Trouble troubleOf(Object error, [StackTrace? trace]) {
  if (error is Trouble) return error;
  FlutterError.reportError(
    FlutterErrorDetails(exception: error, stack: trace, library: 'app'),
  );
  return Trouble(TroubleKind.broken, detail: '$error');
}

/// For a page with buttons that take a moment.
///
///     FcButton(
///       label: words.appSave,
///       busy: isBusy(),
///       onPressed: () => act(() => agents.save(agent)),
///     )
mixin Acting<W extends StatefulWidget> on State<W> {
  final Set<Object> _busy = {};

  /// Whether the action with this [key] is at work.
  bool isBusy([Object key = 0]) => _busy.contains(key);

  /// Like [attempt]. A second one with the same [key] does nothing while the
  /// first is at work.
  Future<bool> act(
    Future<void> Function() action, {
    Object key = 0,
    String? done,
    String Function(Trouble trouble)? say,
  }) async {
    if (!_busy.add(key)) return false;
    setState(() {});
    try {
      return await attempt(context, action, done: done, say: say);
    } finally {
      _busy.remove(key);
      if (mounted) setState(() {});
    }
  }
}

/// Puts [text] on the clipboard and says so. With [isSecret], as for a key, the
/// system does not show it in its preview.
Future<void> copyText(
  BuildContext context,
  String text, {
  bool isSecret = false,
}) => attempt(context, () async {
  final done = context.words.appCopied;
  if (isSecret) {
    final services = ProviderScope.containerOf(context, listen: false);
    await services.read(outsideProvider).copySecret(text);
  } else {
    await Clipboard.setData(ClipboardData(text: text));
  }
  if (context.mounted) showFcNotice(context, done, icon: FcIcon.copy);
});
