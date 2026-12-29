import 'package:fc_llm/fc_llm.dart' show MediaPart;
import 'package:fc_runtime/fc_runtime.dart' show ToolResult;

import '../../phone/screen_control.dart';
import '../phone_tool.dart';
import '../support/output.dart';
import 'protected_apps.dart';
import 'screen_picture.dart';
import 'screen_session.dart';

/// Tells the agent what the screen shows: what changed since it last heard of
/// it, or all of it, and a picture where words say too little.
final class ScreenReport {
  const ScreenReport(this._control, this._request);

  final ScreenSession _control;
  final ToolRequest _request;

  /// What became of the screen, after [note]. A touch that [wasTouched] and
  /// changed no words may have changed the picture. [place] is where it was.
  Future<ToolResult> changes({
    String? note,
    bool isError = false,
    bool wasTouched = false,
    String? place,
  }) async {
    final before = _control.told;
    final seen = _control.seen;
    final changes = before == null || before.view.appId != seen?.view.appId
        ? null
        : seen!.outline.changesSince(before.outline);
    return _told(
      changes == null
          ? _whole(seen)
          : changes.isEmpty
          ? 'Nothing on the screen changed.'
          : 'What changed on the screen:\n$changes',
      note: note,
      isError: isError,
      isUnchanged: changes == '',
      wasTouched: wasTouched,
      place: place,
    );
  }

  /// The lines from [offset] on.
  Future<ToolResult> all({int offset = 0}) =>
      _told(_whole(_control.seen, offset: offset));

  /// Only the lines that have [words] in them.
  Future<ToolResult> only(String words) {
    final seen = _control.seen;
    if (seen == null) return all();
    final lines = [for (final it in seen.find(words)) ?seen.lineOf(it)];
    return _told(
      lines.isEmpty
          ? 'Nothing on the screen is called "${oneLineOf(words, 60)}".'
          : 'In ${oneLineOf(seen.view.app, 60)}:\n${lines.join('\n')}',
      isPart: true,
    );
  }

  String _whole(ScreenPicture? seen, {int offset = 0}) => seen != null
      ? 'In ${oneLineOf(seen.view.app, 60)}:\n'
            '${seen.outline.part(offset: offset)}'
      : whyUnseen(_control);

  /// What there is to say while no allowed app is in front.
  static String whyUnseen(ScreenSession control) => switch (control.elsewhere) {
    null =>
      control.unseen ??
          'The app did not come to the front. Look again in a moment.',
    final view => elsewhere(view),
  };

  /// About an app in front that is not for the agent.
  static String elsewhere(ScreenView view) {
    final name = oneLineOf(view.app, 60);
    final reason = reasonToProtect(view.appId);
    return reason == null
        ? 'Now $name is in front, which the user has not allowed, so it is not '
              'shown. Press back, or use open_app with "current" if you need it: '
              'the user decides about it.'
        : 'Now $name is in front. It is not for agents: $reason. Press back, or '
              'let the user finish there.';
  }

  Future<ToolResult> _told(
    String text, {
    String? note,
    bool isError = false,
    bool isUnchanged = false,
    bool wasTouched = false,
    bool isPart = false,
    String? place,
  }) async {
    final seen = _control.seen;
    // Null is up to us.
    final isWanted = _request.arguments.flag('picture');
    final needsEyes = !isPart && (seen?.needsEyes ?? false) && !isUnchanged;
    final (picture, about) =
        seen == null ||
            isWanted == false ||
            isWanted == null && !needsEyes && !(isUnchanged && wasTouched)
        ? (null, null)
        : await _picture(seen, isWanted: isWanted ?? false);
    _control
      ..checkNotStopped()
      ..tell(isPart: isPart);
    return ToolResult(
      text: [
        ?note,
        text,
        ?about,
        if (isUnchanged && wasTouched && picture == null && place != null)
          'What you touched is at $place, if a tap on a point works better.',
      ].join('\n'),
      isError: isError,
      media: [?picture],
    );
  }

  Future<(MediaPart?, String?)> _picture(
    ScreenPicture seen, {
    required bool isWanted,
  }) async {
    if (seen.showsSecrets) {
      return (
        null,
        isWanted
            ? 'No picture while a code or a card number is filled in.'
            : null,
      );
    }
    final shot = await _control.undisturbed(
      _request.cancel,
      () => _control.screen.picture(marks: seen.marks),
    );
    if (shot == null) {
      return (null, isWanted ? 'This app allows no picture.' : null);
    }
    final file = shot.file;
    var isKept = false;
    try {
      _control.checkNotStopped();
      if (shot.isSame && !isWanted) {
        return (null, 'It looks the same as in the last picture.');
      }
      final part = await _request.media.attach(
        file.path,
        mimeType: file.mimeType,
        name: 'screen.${file.mimeType == 'image/png' ? 'png' : 'jpg'}',
      );
      isKept = part.blob.path == file.path;
      return (part, null);
    } finally {
      if (!isKept) WorkspaceFolder.discard(file);
    }
  }
}

extension NotedResult on ToolResult {
  /// With [notes] of ours before what the screen says.
  ToolResult withNotes(List<String> notes) => notes.isEmpty
      ? this
      : ToolResult(
          text: [...notes, text].join('\n'),
          isError: isError,
          media: media,
          wasExecuted: wasExecuted,
        );
}
