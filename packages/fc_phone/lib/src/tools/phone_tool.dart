import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../phone/ability.dart';
import '../phone/phone.dart';
import '../phone/phone_error.dart';
import 'support/arguments.dart';
import 'support/local_zone.dart';
import 'support/media.dart';
import 'support/tool_error.dart';
import 'support/workspace.dart';

export 'support/arguments.dart';
export 'support/local_zone.dart';
export 'support/media.dart';
export 'support/times.dart';
export 'support/tool_error.dart';
export 'support/workspace.dart';

/// One tool about the phone. `PhoneTools` offers it to the runtime.
abstract base class PhoneTool {
  const PhoneTool();

  /// The tool as this phone has it now, or null where it cannot have it.
  /// Asked again after every change of the phone, so it must cost nothing.
  HostTool? offer(Phone phone);

  /// Runs a call of the tool that [offer] described. It may throw
  /// [PhoneToolError], `PhoneUnavailable`, `PhoneFailed` and
  /// [CancelledException].
  Future<ToolResult> run(ToolRequest request);

  /// Says what the call would do, for the user who decides about it. Changes
  /// nothing; what the phone knows about it comes from [ToolRequest.find].
  /// Arguments that [run] refuses may be refused here in the same way.
  Future<ToolActionSummary> describe(ToolRequest request);

  /// Ends what was lent for the turn [turnId].
  Future<void> endTurn(String turnId) async {}

  /// Releases what the tool keeps between calls.
  Future<void> close() async {}
}

/// A tool that operates other apps on the screen.
abstract interface class OperatesScreen {
  /// As in [HostToolProvider].
  ScreenReach get reach;

  /// Emits when [reach] changes.
  Stream<ScreenReach> get reaches;

  /// As in [HostToolProvider].
  Future<void> beginAnew();

  /// As in [HostToolProvider].
  Future<void> userAsked({required bool isWaiting});
}

/// One call of a tool and what it may use.
final class ToolRequest {
  const ToolRequest({
    required this.phone,
    required this.context,
    required this.arguments,
    required this.clock,
    required this.zone,
    required this.media,
    required this.askedBy,
    this.messenger,
    this.say = const Phrases(),
  });

  final Phone phone;
  final ToolContext context;
  final Arguments arguments;
  final Clock clock;
  final LocalZone zone;
  final MediaShelf media;

  /// The agent that asks, as the user knows it.
  final String askedBy;

  /// As in [HostToolCall].
  final String? messenger;

  /// The language of the user, for [PhoneTool.describe].
  final Phrases say;

  CancelToken get cancel => context.cancel;

  WorkspaceFolder get workspace => WorkspaceFolder(context.workspace);

  /// Waits for something the phone does, but not longer than the call lasts.
  /// [discard] gets what arrives after the call was cancelled, to delete the
  /// files nobody is going to take.
  Future<T> wait<T>(Future<T> work, {void Function(T late)? discard}) async {
    try {
      return await cancel.race(work);
    } on CancelledException {
      if (discard != null) {
        work.then(discard, onError: (Object _) {}).ignore();
      }
      rethrow;
    }
  }

  /// [PhoneAccess.ensure] that can be cancelled while the user is asked.
  Future<void> need(PhoneAbility ability) async {
    cancel.throwIfCancelled();
    await wait(phone.ensure(ability));
  }

  /// Whether the user shows the app only a part of [ability], such as chosen
  /// photos. What is missing then can exist all the same.
  bool seesOnlyPart(PhoneAbility ability) =>
      phone.permission(ability) == PermissionState.limited;

  /// Looks something up for a card. Null when the phone does not know it, may
  /// not be asked or takes too long: the card is shown without it then.
  Future<T?> find<T>(PhoneAbility ability, Future<T?> Function() work) async {
    cancel.throwIfCancelled();
    switch (phone.permission(ability)) {
      case PermissionState.notAsked || PermissionState.denied:
        return null;
      case PermissionState.granted || PermissionState.limited:
    }
    try {
      return await cancel.race(work()).timeout(_patience);
    } on PhoneUnavailable {
      return null;
    } on PhoneFailed {
      return null;
    } on TimeoutException {
      return null;
    }
  }

  /// Of the three seconds the runtime waits for a card, so that two of these
  /// fit in.
  static const Duration _patience = Duration(milliseconds: 1200);

  /// Ends the call at once when the app is not in front of the user. [what]
  /// completes "… needs the app on the screen".
  void needScreen(String what) {
    if (!phone.isOnScreen) {
      throw PhoneToolError(
        '$what only works while the app is open on the screen of the phone. '
        'Ask the user to open FlutterClaw.',
      );
    }
  }
}

/// Why a tool that needs [ability] cannot work, or null when it can, possibly
/// after asking the user.
String? refusalOf(Phone phone, PhoneAbility ability) =>
    phone.permission(ability) == PermissionState.denied
    ? phone.refusal(ability)
    : null;
