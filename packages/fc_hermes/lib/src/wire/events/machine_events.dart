part of 'event.dart';

/// The first frame of every connection.
final class GatewayReadyEvent extends HermesEvent {
  const GatewayReadyEvent(this.ready);

  final HermesReady ready;
}

/// Something of the server changed and should be read again. These carry no
/// content on purpose.
enum ChangeTopic {
  cron('cron.changed'),
  platforms('platforms.changed'),
  pairing('pairing.changed'),
  skills('skills.changed'),
  models('model_catalog.changed'),
  botRelay('bot_relay.outbox.pending');

  const ChangeTopic(this.wireName);

  final String wireName;
}

/// A [ChangeTopic] changed.
final class ChangedEvent extends HermesEvent {
  const ChangedEvent(this.topic);

  final ChangeTopic topic;
}

/// The projects of some profiles changed.
final class ProjectsChangedEvent extends HermesEvent {
  const ProjectsChangedEvent(this.profiles);

  final List<String> profiles;
}

/// Group chats changed. An empty list means that any may have.
final class GroupsChangedEvent extends HermesEvent {
  const GroupsChangedEvent(this.roomIds);

  final List<String> roomIds;
}

/// The server finished checking whether it can reach a model.
final class SetupReadyEvent extends HermesEvent {
  SetupReadyEvent._(JsonMap json)
    : isProviderConfigured = json.flag('provider_configured'),
      provider = json.text('inference_provider'),
      error = json.text('error'),
      errorCode = json.text('error_code'),
      isRetryable = json.flag('retryable');

  final bool isProviderConfigured;
  final String? provider;
  final String? error;
  final String? errorCode;
  final bool isRetryable;
}

/// The guided first chat ended.
final class OnboardingEndedEvent extends HermesEvent {
  const OnboardingEndedEvent({required this.sessionId, required this.outcome});

  final String sessionId;
  final String outcome;
}

/// The sign-in of a model provider became valid or invalid.
final class ProviderAuthChangedEvent extends HermesEvent {
  ProviderAuthChangedEvent._(JsonMap json)
    : provider = json.requireStr('provider'),
      label = json.str('provider_label') ?? '',
      status = json.str('status') ?? '',
      detail = json.text('detail') ?? json.text('reason'),
      command = json.text('cli_command'),
      profile = json.text('profile');

  final String provider;
  final String label;

  /// `healthy`, `stale` or `absent`.
  final String status;
  final String? detail;

  /// What to run on the server to sign in again.
  final String? command;
  final String? profile;
}

/// A message the server wants to be seen.
final class NotificationShowEvent extends HermesEvent {
  NotificationShowEvent._(JsonMap json)
    : text = json.requireStr('text'),
      level = json.str('level') ?? 'info',
      kind = json.str('kind') ?? '',
      key = json.text('key'),
      detail = json.text('detail'),
      duration = switch (json.integer('ttl_ms')) {
        null => null,
        final ms => Duration(milliseconds: ms),
      };

  final String text;
  final String level;
  final String kind;

  /// A later notification with the same key replaces this one.
  final String? key;
  final String? detail;
  final Duration? duration;
}

/// A notification is no longer true.
final class NotificationClearEvent extends HermesEvent {
  const NotificationClearEvent({required this.key, this.scope});

  final String key;
  final String? scope;
}

/// A hint about a control of the desktop app.
final class TipShowEvent extends HermesEvent {
  TipShowEvent._(JsonMap json)
    : selector = json.str('selector') ?? '',
      text = json.requireStr('text'),
      title = json.text('title');

  final String selector;
  final String text;
  final String? title;
}

/// The page that a plugin adds to the desktop app is another one now.
final class PluginsChangedEvent extends HermesEvent {
  const PluginsChangedEvent();
}

/// The colours of the server's own apps changed.
final class SkinChangedEvent extends HermesEvent {
  const SkinChangedEvent(this.skin);

  final JsonMap skin;
}

/// What changed about the virtual screen of a profile.
enum DisplayChange { status, lease, installLog, installDone }

/// The virtual screen the agent works on changed.
final class DisplayEvent extends HermesEvent {
  const DisplayEvent(this.change, this.profileKey, this.details);

  final DisplayChange change;
  final String? profileKey;
  final JsonMap details;
}

/// The agent opened or closed a page beside the chat.
final class PreviewEvent extends HermesEvent {
  const PreviewEvent({this.url, this.label, this.isOpen = true});

  /// Null when every preview closes.
  final String? url;
  final String? label;
  final bool isOpen;
}

/// The agent asks a desktop app to show one of its panes.
final class PaneRevealEvent extends HermesEvent {
  const PaneRevealEvent(this.pane);

  final String pane;
}

enum VoiceChange { interrupted, status, partial, transcript }

/// Voice input or output on the server's own microphone and speaker.
final class VoiceEvent extends HermesEvent {
  const VoiceEvent(this.change, {this.text});

  final VoiceChange change;

  /// The state or the recognised words.
  final String? text;
}

/// The server heard its wake word.
final class WakeDetectedEvent extends HermesEvent {
  const WakeDetectedEvent({
    required this.phrase,
    required this.startsNewSession,
    this.profile,
  });

  final String phrase;
  final bool startsNewSession;
  final String? profile;
}

/// The desktop pet changed.
final class PetEvent extends HermesEvent {
  const PetEvent(this.kind, this.details);

  final String kind;
  final JsonMap details;
}
