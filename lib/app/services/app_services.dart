import 'package:fc_client/fc_client.dart' show Fleet;
import 'package:fc_phone/fc_phone.dart' show Phone;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import '../../local/this_phone.dart';
import '../state/preferences.dart';
import 'app_lock.dart';
import 'built_in_ai.dart';
import 'call_line.dart';
import 'lending_desk.dart';
import 'linux_home.dart';
import 'log_book.dart';
import 'nearby_machines.dart';
import 'notices.dart';
import 'open_models.dart';
import 'outside.dart';
import 'own_recognition.dart';
import 'recordings.dart';
import 'server_watch.dart';
import 'speech.dart';
import 'web_pictures.dart';

export 'package:flutter_riverpod/flutter_riverpod.dart'
    show ConsumerState, ConsumerStatefulWidget, ConsumerWidget, WidgetRef;

/// Everything the screens need, put together once when the app starts. Tests put
/// it together from fakes.
final class AppServices {
  const AppServices({
    required this.facts,
    required this.preferences,
    required this.lock,
    required this.fleet,
    required this.nearby,
    required this.thisPhone,
    required this.phone,
    required this.lending,
    required this.notices,
    required this.linux,
    required this.builtIn,
    required this.openModels,
    required this.speech,
    required this.ownRecognition,
    required this.line,
    required this.recordings,
    required this.webPictures,
    required this.outside,
    required this.server,
    required this.log,
    this.now = DateTime.now,
  });

  final AppFacts facts;
  final Preferences preferences;
  final AppLock lock;
  final Fleet fleet;
  final NearbyMachines nearby;
  final ThisPhone thisPhone;
  final Phone phone;
  final LendingDesk lending;
  final Notices notices;
  final LinuxHome linux;
  final BuiltInAi builtIn;
  final OpenModels openModels;
  final Speech speech;
  final OwnRecognition ownRecognition;
  final CallLine line;
  final Recordings recordings;
  final WebPictures webPictures;
  final Outside outside;
  final ServerWatch server;
  final LogBook log;

  /// The time, which stands still in pictures.
  final DateTime Function() now;

  List<Override> get overrides => [
    factsProvider.overrideWithValue(facts),
    preferencesProvider.overrideWithValue(preferences),
    lockProvider.overrideWithValue(lock),
    fleetProvider.overrideWithValue(fleet),
    nearbyProvider.overrideWithValue(nearby),
    thisPhoneProvider.overrideWithValue(thisPhone),
    phoneProvider.overrideWithValue(phone),
    lendingProvider.overrideWithValue(lending),
    noticesProvider.overrideWithValue(notices),
    linuxProvider.overrideWithValue(linux),
    builtInProvider.overrideWithValue(builtIn),
    openModelsProvider.overrideWithValue(openModels),
    speechProvider.overrideWithValue(speech),
    ownRecognitionProvider.overrideWithValue(ownRecognition),
    lineProvider.overrideWithValue(line),
    recordingsProvider.overrideWithValue(recordings),
    webPicturesProvider.overrideWithValue(webPictures),
    outsideProvider.overrideWithValue(outside),
    serverWatchProvider.overrideWithValue(server),
    logProvider.overrideWithValue(log),
    nowProvider.overrideWithValue(now),
  ];
}

/// About the app and the phone it runs on.
final class AppFacts {
  const AppFacts({
    required this.version,
    required this.build,
    required this.isAndroid,
    required this.deviceName,
    required this.systemVersion,
    this.canControlScreen = false,
    this.hasOldLinux = false,
  });

  final String version;
  final String build;
  final bool isAndroid;

  /// "Ana's iPhone", or the model where the name is not known.
  final String deviceName;
  final String systemVersion;

  /// Not on iOS, which lets no app use another one.
  final bool canControlScreen;

  /// Whether agents had a Linux in version 1 that this one cannot use. On iOS
  /// everybody who comes from version 1 had one.
  final bool hasOldLinux;
}

Provider<T> _given<T>() =>
    Provider<T>((ref) => throw StateError('$T comes from AppServices'));

final factsProvider = _given<AppFacts>();
final preferencesProvider = _given<Preferences>();
final lockProvider = _given<AppLock>();

/// All machines, this phone included.
final fleetProvider = _given<Fleet>();
final nearbyProvider = _given<NearbyMachines>();

/// The agents, accounts and settings of this phone.
final thisPhoneProvider = _given<ThisPhone>();

/// Calendar, camera, contacts and everything else the phone can do.
final phoneProvider = _given<Phone>();
final lendingProvider = _given<LendingDesk>();
final noticesProvider = _given<Notices>();
final linuxProvider = _given<LinuxHome>();

/// The AI that the phone brings with it.
final builtInProvider = _given<BuiltInAi>();
final openModelsProvider = _given<OpenModels>();
final speechProvider = _given<Speech>();

/// TinyASR, which the user can turn on.
final ownRecognitionProvider = _given<OwnRecognition>();

/// The microphone and the loudspeaker of a live call.
final lineProvider = _given<CallLine>();

/// Voice messages and other sounds in chats.
final recordingsProvider = _given<Recordings>();

/// Pictures from the web in answers.
final webPicturesProvider = _given<WebPictures>();

/// Browser, other apps, camera, pictures and files.
final outsideProvider = _given<Outside>();

/// This phone as a server.
final serverWatchProvider = _given<ServerWatch>();
final logProvider = _given<LogBook>();
final nowProvider = _given<DateTime Function()>();
