import 'package:fc_client/fc_client.dart' show ChatFile, ChatRef;
import 'package:flutter/widgets.dart';

export 'package:fc_client/fc_client.dart' show ChatFile, ChatRef;

/// What the app exchanges with the rest of the phone: the browser, other apps,
/// the camera and the files of the user.
///
/// Whatever the user has to allow is asked for by the system at that moment.
/// Methods that cannot do their work throw a `Trouble`; a user who changes their
/// mind is not an error.
abstract interface class Outside {
  /// Shows [page] in a browser sheet above the app, which knows the sign-ins of
  /// the user's browser. Completes when the sheet is closed.
  Future<void> browse(Uri page);

  /// Opens [address] in the app made for it: a web page, a mail, a map. False
  /// when there is none.
  Future<bool> open(Uri address);

  /// The page of this app in the settings of the system.
  Future<void> openSystemSettings();

  /// Whether the system leaves this app alone in the background. False when it
  /// holds it back to save battery, and null when nobody can tell.
  Future<bool?> isFreeInBackground();

  /// When the phone last ended the agents while they worked in the background,
  /// if that was in the last days. Null otherwise, and when nobody can tell.
  Future<UnwantedStop?> lastUnwantedStop();

  /// Pictures and videos from the library. Empty when the user chooses none.
  ///
  /// If the system ends the app in the meantime, [lostPictures] has them for
  /// [chat] at the next start.
  Future<List<ChatFile>> pickPhotos({bool several = true, ChatRef? chat});

  /// A new picture. Null when the user takes none, and on phones without a camera.
  /// For [chat] see [pickPhotos].
  Future<ChatFile?> takePicture({ChatRef? chat});

  /// What the user took or chose for a chat while the system ended the app. Null
  /// when there is nothing. To be asked once, when there is a window.
  Future<LostPictures?> lostPictures();

  Future<List<ChatFile>> pickFiles({bool several = true});

  /// Whether [pasteFiles] has something to paste. The system neither asks the user
  /// for this nor tells them.
  Future<bool> canPasteFiles();

  /// The pictures and files that the user has copied. Empty when it was a text, even
  /// one with pictures in it. Throws `TroubleKind.notFound` when none can be read,
  /// also because the user does not allow it, and `TroubleKind.tooLarge`.
  Future<List<ChatFile>> pasteFiles();

  /// Puts a key, a password or a code on the clipboard. The system does not show it
  /// in its preview and does not hand it on, as far as it can.
  Future<void> copySecret(String text);

  /// Offers something to other apps. [from] is the button that was tapped; the
  /// sheet points to it on large screens.
  Future<void> share({
    String? text,
    List<ChatFile> files = const [],
    BuildContext? from,
  });

  /// Lets the user choose a place for [file]. False when they choose none.
  Future<bool> save(ChatFile file);

  /// The picture of the camera, which reads codes as long as it is shown. Every
  /// code is reported once. Nothing but a message is shown when [onObstacle] is
  /// called.
  Widget scanner({
    required ValueChanged<String> onCode,
    required ValueChanged<ScannerObstacle> onObstacle,
  });
}

typedef LostPictures = ({ChatRef chat, List<ChatFile> files});

/// The app was ended, and neither the user nor an update did it.
final class UnwantedStop {
  const UnwantedStop(this.at, this.reason);

  final DateTime at;
  final StopReason reason;
}

enum StopReason {
  /// Other apps needed the memory.
  memory,

  /// The app itself failed.
  failure,

  /// The system does not say more.
  system,
}

enum ScannerObstacle {
  /// The user does not allow the camera.
  notAllowed,

  /// There is no camera, or something else uses it.
  noCamera,
}
