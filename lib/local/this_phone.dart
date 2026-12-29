/// What only this phone lets the app do: change agents, connect accounts and
/// messengers, decide who may come in from outside.
///
/// Chats, routines and the list of agents go through `Fleet`, where this phone is
/// one machine among others.
library;

import 'package:fc_client/fc_client.dart' show Live, Trouble;
import 'package:fc_runtime/fc_runtime.dart' show MigrationReport;

import 'api/accounts.dart';
import 'api/agents.dart';
import 'api/channels.dart';
import 'api/commands.dart';
import 'api/connections.dart';
import 'api/energy.dart';
import 'api/mail.dart';
import 'api/media_work.dart';
import 'api/services.dart';
import 'api/settings.dart';
import 'api/storage.dart';
import 'api/triggers.dart';
import 'api/voice_calls.dart';
import 'api/web_search.dart';

export 'package:fc_client/fc_client.dart' show Live, Trouble, TroubleKind;
export 'package:fc_runtime/fc_runtime.dart'
    show
        MigrationCounts,
        MigrationNotice,
        MigrationNoticeKind,
        MigrationReport,
        RoutineIssue;

export 'api/accounts.dart';
export 'api/agents.dart';
export 'api/channels.dart';
export 'api/commands.dart';
export 'api/connections.dart';
export 'api/energy.dart';
export 'api/mail.dart';
export 'api/media_work.dart';
export 'api/services.dart';
export 'api/settings.dart';
export 'api/storage.dart';
export 'api/triggers.dart';
export 'api/voice_calls.dart';
export 'api/web_search.dart';

/// Every method that changes something completes when the change is on disk, and
/// throws a [Trouble] when it could not be made. Every `Live` has the last known
/// value from the first moment on; while the phone is starting it is empty.
abstract interface class ThisPhone {
  Live<PhoneState> get state;
  Live<PhoneEnergy> get energy;

  PhoneAgents get agents;
  Accounts get accounts;
  Channels get channels;
  Services get services;
  Mail get mail;
  WebSearch get webSearch;
  MediaWork get mediaWork;
  VoiceCalls get voiceCalls;
  Connections get connections;
  ShellCommands get shellCommands;
  PhoneSettings get settings;
  Storage get storage;
  PhoneTriggers get triggers;

  /// Tries again after [PhoneBroken].
  Future<void> restart();

  /// Starts with new agents after a [PhoneBroken.canStartWithoutOld]. The data
  /// of version 1 stays where it is, see [Storage.moveInOldVersion].
  Future<void> startWithoutOldVersion();
}

sealed class PhoneState {
  const PhoneState();

  /// Whether the user has known version 1, as far as the phone can tell now.
  bool get isFromVersion1 => false;
}

final class PhoneStarting extends PhoneState {
  const PhoneStarting();
}

/// The data of version 1 is being taken over. Happens once.
final class PhoneMovingIn extends PhoneState {
  const PhoneMovingIn(this.done);

  /// From 0 to 1.
  final double done;
}

final class PhoneReady extends PhoneState {
  const PhoneReady({this.movedIn});

  /// What was taken over from version 1, on a phone that had it. Also after the
  /// app was closed in between: the welcome shows it until the user has seen it.
  final MigrationReport? movedIn;

  @override
  bool get isFromVersion1 => movedIn != null;
}

/// The agents of this phone cannot be used. Other machines can.
final class PhoneBroken extends PhoneState {
  const PhoneBroken(
    this.detail, {
    this.isStorageFull = false,
    this.missingBytes,
    this.canStartWithoutOld = false,
  });

  /// For the technically minded, in English.
  final String detail;
  final bool isStorageFull;

  /// How much space has to be freed first, when that is known.
  final int? missingBytes;

  /// Only the data of version 1 is in the way, which cannot be moved in now.
  final bool canStartWithoutOld;
}
