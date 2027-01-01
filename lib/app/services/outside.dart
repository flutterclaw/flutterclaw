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

  /// Closes the sheet of [browse], for a sign-in that is done. Does nothing when
  /// it is closed already.
  Future<void> closeBrowser();

  /// Opens [address] in the app made for it: a web page, a mail, a map. False
  /// when there is none.
  Future<bool> open(Uri address);

  /// The page of this app in the settings of the system.
  Future<void> openSystemSettings();

  /// Lets the user decide that Android does not hold the app back to save
  /// battery: with a question of the system, and on its page where there is no
  /// such question. Throws `TroubleKind.unsupported` on iOS.
  Future<void> askForBackground();

  /// Whether Android leaves this app alone in the background. False when it holds
  /// it back to save battery. Null on iOS, and when nobody can tell.
  Future<bool?> isFreeInBackground();

  /// When the phone last ended the agents while they worked in the background,
  /// if that was in the last days. Null otherwise, and when nobody can tell.
  Future<UnwantedStop?> lastUnwantedStop();

  /// Since when the system keeps the agents running and why, and whether they were
  /// gone before that, which only Android tells. Null while it does not.
  Future<ServiceRun?> serviceRun();

  /// Keeps the screen from turning off by itself, for as long as the app is open.
  Future<void> keepScreenOn({required bool isOn});

  /// Turns the light of the screen down, or gives the user's brightness back.
  /// The system does that by itself while the app is not in front.
  Future<void> dimScreen({required bool isOn});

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

/// The time the agents have been able to answer without a break.
final class ServiceRun {
  const ServiceRun({required this.since, required this.start, this.outage});

  final DateTime since;
  final ServiceStart start;

  /// Null when they were not missed before.
  final Outage? outage;
}

/// What the service was started by.
enum ServiceStart {
  /// The app was open, or an agent of it had work to do.
  app,

  /// The phone was turned on.
  phoneOn,
  update,
  charger,

  /// The app looked after itself and found that the service was gone.
  recovery,

  /// Android ended the process and started it again.
  system,
}

/// The agents were to be reachable and were not.
final class Outage {
  const Outage({required this.from, required this.to, required this.reason});

  /// Never too early by more than the time between two looks at the service.
  final DateTime from;
  final DateTime to;
  final OutageReason reason;
}

enum OutageReason {
  phoneOff,
  update,

  /// See [StopReason].
  memory,
  failure,
  system,

  /// Nobody knows how the process ended.
  unknown,
}

enum ScannerObstacle {
  /// The user does not allow the camera.
  notAllowed,

  /// There is no camera, or something else uses it.
  noCamera,
}
