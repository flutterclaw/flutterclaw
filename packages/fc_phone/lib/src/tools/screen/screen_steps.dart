import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/screen_control.dart';
import '../phone_tool.dart';
import 'screen_picture.dart';
import 'screen_session.dart';

/// Looks at the screen and waits for it.
abstract final class ScreenSteps {
  /// Those that are left out open what agents never touch.
  static const List<String> keys = ['back', 'home', 'enter'];

  static const String _usedMeanwhile =
      'The user has used the phone meanwhile, so this was not done. Look at '
      'what is there now, and go on from it.';
  static const String _cameBetween =
      'The user touched the screen at that moment. Nobody knows whether this '
      'was done, so it is not done again.';

  /// Does [action] in [control] and tells what became of the screen.
  static Future<ToolResult> run(
    ScreenSession control,
    ToolRequest request,
    String action,
  ) => switch (action) {
    'look' => _look(control, request),
    'wait' => _wait(control, request),
    _ => _touch(control, request, action),
  };

  static Future<ToolResult> _touch(
    ScreenSession control,
    ToolRequest request,
    String action,
  ) async {
    final cancel = request.cancel;
    final args = request.arguments;
    final key = action == 'press' ? args.choice('key', keys) : null;
    // What is in front may have changed since the model looked.
    final before = control.seen;
    final view = await control.undisturbed(cancel, control.screen.look);
    control.checkNotStopped();
    if (control.apps.contains(view.appId)) {
      control.take(view);
    } else {
      control.seen = null;
      if (key != 'back' && key != 'home') {
        return ToolResult(text: ScreenSession.tellElsewhere(view));
      }
    }
    cancel.throwIfCancelled();
    // Its numbers and points are those of a screen the user has left since.
    var note = control.isDisturbed ? _usedMeanwhile : null;
    if (note == null) {
      try {
        await _do(control, args, action, before, key);
      } on ScreenPaused {
        note = _cameBetween;
      }
    }
    await control.undisturbed(cancel, () => control.settle(cancel));
    return control.show(before: note == null ? before : null, note: note);
  }

  static Future<void> _do(
    ScreenSession control,
    Arguments args,
    String action,
    ScreenPicture? before,
    String? key,
  ) => switch (action) {
    'tap' ||
    'long_press' => control.tap(args, before, isLong: action == 'long_press'),
    'type' => control.type(args, before),
    'swipe' => control.swipe(args),
    'scroll' => control.scroll(args, before),
    _ => control.press(ScreenKey.values.byName(key!)),
  };

  static Future<ToolResult> _wait(
    ScreenSession control,
    ToolRequest request,
  ) async {
    final cancel = request.cancel;
    final seconds = request.arguments.integer('seconds', min: 1, max: 60) ?? 10;
    final before = control.seen;
    final hasChanged = await control.undisturbed(
      cancel,
      () => control.change(cancel, seconds),
    );
    if (!hasChanged) {
      control.checkNotStopped();
      return ToolResult(
        text: 'Nothing on the screen changed within $seconds seconds.',
      );
    }
    await control.undisturbed(cancel, () => control.settle(cancel));
    return control.show(before: before);
  }

  static Future<ToolResult> _look(
    ScreenSession control,
    ToolRequest request,
  ) async {
    final args = request.arguments;
    final withPicture = args.flag('picture') ?? false;
    final offset = args.integer('offset', min: 0, max: 10000) ?? 0;
    final view = await control.undisturbed(
      request.cancel,
      () => control.screen.look(withPicture: withPicture),
    );
    final file = view.picture;
    var isKept = false;
    try {
      control.checkNotStopped();
      control.isDisturbed = false;
      if (!control.apps.contains(view.appId)) {
        return ToolResult(text: ScreenSession.tellElsewhere(view));
      }
      control.take(view);
      final text = control.texts(control.seen!.outline.part(offset: offset));
      if (!withPicture) return ToolResult(text: text);
      if (file == null) {
        return ToolResult(text: '$text\nThis app allows no picture.');
      }
      if (control.seen!.showsSecrets) {
        return ToolResult(
          text: '$text\nNo picture while a code or a card number is filled in.',
        );
      }
      control.pictured(view, width: file.width);
      final part = await request.media.attach(
        file.path,
        mimeType: file.mimeType,
        name: 'screen.${file.mimeType == 'image/png' ? 'png' : 'jpg'}',
      );
      isKept = part.blob.path == file.path;
      return ToolResult(text: text, media: [part]);
    } finally {
      if (file != null && !isKept) WorkspaceFolder.discard(file);
    }
  }
}
