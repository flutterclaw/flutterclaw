import 'package:fc_client/fc_client.dart';
import 'package:fc_runtime/fc_runtime.dart' show CronTrigger;
import 'package:flutter/foundation.dart';

/// What can make a routine run, as the editor offers it.
enum TriggerKind {
  page,
  file,
  mail,
  message,
  arrive,
  leave,
  charger,
  webhook;

  bool get isPlace => this == arrive || this == leave;

  /// Whether the phone has to look again and again.
  bool get looks => this == page || this == file || this == mail;
}

/// What a routine waits for, as the form holds it. What was entered for one kind
/// stays when the user looks at another one.
@immutable
final class TriggerDraft {
  const TriggerDraft({
    this.kind = TriggerKind.page,
    this.address = '',
    this.path = '',
    this.text = '',
    this.every = CronTrigger.defaultPace,
    this.mailAccount,
    this.sender = '',
    this.channel,
    this.chat,
    this.placeName = '',
    this.position = '',
    this.radius = CronTrigger.defaultRadius,
  });

  factory TriggerDraft.of(RoutineTrigger trigger) => switch (trigger) {
    PageChanges(:final url, :final every, :final text) => TriggerDraft(
      address: url,
      every: every,
      text: text ?? '',
    ),
    FileChanges(:final path, :final every, :final text) => TriggerDraft(
      kind: TriggerKind.file,
      path: path,
      every: every,
      text: text ?? '',
    ),
    MailComes(:final account, :final from, :final every, :final text) =>
      TriggerDraft(
        kind: TriggerKind.mail,
        mailAccount: account,
        sender: from ?? '',
        every: every,
        text: text ?? '',
      ),
    MessageComes(:final channel, :final chat, :final text) => TriggerDraft(
      kind: TriggerKind.message,
      channel: channel,
      chat: chat,
      text: text ?? '',
    ),
    PlaceCrosses(
      :final name,
      :final latitude,
      :final longitude,
      :final radius,
      :final isLeaving,
    ) =>
      TriggerDraft(
        kind: isLeaving ? TriggerKind.leave : TriggerKind.arrive,
        placeName: name,
        position: positionText(latitude, longitude),
        radius: radius,
      ),
    ChargingBegins() => const TriggerDraft(kind: TriggerKind.charger),
    WebhookCalls() => const TriggerDraft(kind: TriggerKind.webhook),
  };

  /// "52.52000, 13.40500", which is a meter exact, as map apps copy it.
  static String positionText(double latitude, double longitude) =>
      '${latitude.toStringAsFixed(5)}, ${longitude.toStringAsFixed(5)}';

  final TriggerKind kind;

  /// Of the page, as it was typed.
  final String address;

  /// Of the file, in the workspace of the agent.
  final String path;

  /// What has to be in what is new. Empty for anything.
  final String text;
  final Duration every;

  /// The address the email comes to. Null for the first account.
  final String? mailAccount;

  /// A part of the name or address of who sends the email. Empty for anybody.
  final String sender;

  /// Null for any messenger.
  final String? channel;

  /// Null for any chat. Only agents name one.
  final String? chat;
  final String placeName;

  /// Latitude and longitude, as they were typed.
  final String position;

  /// In meters.
  final double radius;

  /// Nobody types `https://`.
  Uri? get url {
    final typed = address.trim();
    final uri = Uri.tryParse(typed.contains('://') ? typed : 'https://$typed');
    final isPage =
        uri != null &&
        (uri.isScheme('https') || uri.isScheme('http')) &&
        uri.host.contains('.');
    return isPage ? uri : null;
  }

  /// Null when [position] is no place on earth.
  (double latitude, double longitude)? get coordinates {
    final numbers = RegExp(r'^(-?\d+(?:\.\d+)?)[,;\s]+(-?\d+(?:\.\d+)?)$')
        .firstMatch(position.trim());
    if (numbers == null) return null;
    final latitude = double.parse(numbers[1]!);
    final longitude = double.parse(numbers[2]!);
    return latitude.abs() <= 90 && longitude.abs() <= 180
        ? (latitude, longitude)
        : null;
  }

  bool get isComplete => switch (kind) {
    TriggerKind.page => url != null,
    TriggerKind.file => path.trim().isNotEmpty,
    TriggerKind.arrive || TriggerKind.leave => coordinates != null,
    TriggerKind.mail ||
    TriggerKind.message ||
    TriggerKind.charger ||
    TriggerKind.webhook => true,
  };

  /// What the routine is told. Means something only when it [isComplete].
  RoutineTrigger get trigger {
    final text = this.text.trim().isEmpty ? null : this.text.trim();
    final (latitude, longitude) = coordinates ?? (0.0, 0.0);
    return switch (kind) {
      TriggerKind.page => PageChanges(
        '${url ?? address.trim()}',
        every: every,
        text: text,
      ),
      TriggerKind.file => FileChanges(path.trim(), every: every, text: text),
      TriggerKind.mail => MailComes(
        account: mailAccount,
        from: sender.trim().isEmpty ? null : sender.trim(),
        every: every,
        text: text,
      ),
      TriggerKind.message => MessageComes(
        channel: channel,
        chat: chat,
        text: text,
      ),
      TriggerKind.arrive || TriggerKind.leave => PlaceCrosses(
        name: placeName.trim(),
        latitude: latitude,
        longitude: longitude,
        radius: radius,
        isLeaving: kind == TriggerKind.leave,
      ),
      TriggerKind.charger => const ChargingBegins(),
      TriggerKind.webhook => const WebhookCalls(),
    };
  }

  TriggerDraft copyWith({
    TriggerKind? kind,
    String? address,
    String? path,
    String? text,
    Duration? every,
    String? Function()? mailAccount,
    String? sender,
    String? Function()? channel,
    String? Function()? chat,
    String? placeName,
    String? position,
    double? radius,
  }) => TriggerDraft(
    kind: kind ?? this.kind,
    address: address ?? this.address,
    path: path ?? this.path,
    text: text ?? this.text,
    every: every ?? this.every,
    mailAccount: mailAccount == null ? this.mailAccount : mailAccount(),
    sender: sender ?? this.sender,
    channel: channel == null ? this.channel : channel(),
    chat: chat == null ? this.chat : chat(),
    placeName: placeName ?? this.placeName,
    position: position ?? this.position,
    radius: radius ?? this.radius,
  );

  Object get _identity => (
    kind,
    address,
    path,
    text,
    every,
    mailAccount,
    sender,
    channel,
    chat,
    placeName,
    position,
    radius,
  );

  @override
  bool operator ==(Object other) =>
      other is TriggerDraft && other._identity == _identity;

  @override
  int get hashCode => _identity.hashCode;
}
