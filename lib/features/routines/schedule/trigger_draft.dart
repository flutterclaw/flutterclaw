import 'package:fc_client/fc_client.dart';
import 'package:fc_runtime/fc_runtime.dart' show CronTrigger, isAtHome;
import 'package:flutter/foundation.dart';

/// What can make a routine run, as the editor offers it.
enum TriggerKind {
  page,
  file,
  mail,
  message,
  arrive,
  leave,
  both,
  charger,
  after,
  webhook;

  bool get isPlace => this == arrive || this == leave || this == both;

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
    this.agreesToHome = false,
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
    this.routineId,
    this.routineName,
  });

  factory TriggerDraft.of(RoutineTrigger trigger) => switch (trigger) {
    PageChanges(:final url, :final every, :final text, :final isHome) =>
      TriggerDraft(
        address: url,
        agreesToHome: isHome,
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
      :final way,
    ) =>
      TriggerDraft(
        kind: switch (way) {
          PlaceWay.arrive => TriggerKind.arrive,
          PlaceWay.leave => TriggerKind.leave,
          PlaceWay.both => TriggerKind.both,
        },
        placeName: name,
        position: positionText(latitude, longitude),
        radius: radius,
      ),
    ChargingBegins() => const TriggerDraft(kind: TriggerKind.charger),
    WebhookCalls() => const TriggerDraft(kind: TriggerKind.webhook),
    RoutineEnds(:final routineId, :final name) => TriggerDraft(
      kind: TriggerKind.after,
      routineId: routineId,
      routineName: name,
    ),
  };

  /// "52.52000, 13.40500", which is a meter exact, as map apps copy it.
  static String positionText(double latitude, double longitude) =>
      '${latitude.toStringAsFixed(5)}, ${longitude.toStringAsFixed(5)}';

  final TriggerKind kind;

  /// Of the page, as it was typed.
  final String address;

  /// Whether the user said yes to [address], which is in their own network. It
  /// ends when another address is typed.
  final bool agreesToHome;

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

  /// The routine that runs before, and what it is called.
  final String? routineId;
  final String? routineName;

  /// Nobody types `https://`, and few devices at home understand it.
  Uri? get url {
    final typed = address.trim();
    final isWhole = typed.contains('://');
    final uri = Uri.tryParse(isWhole ? typed : 'https://$typed');
    final isPage =
        uri != null &&
        (uri.isScheme('https') || uri.isScheme('http')) &&
        // `http://nas/` is meant, and `news` is not an address yet.
        (uri.host.contains('.') || isWhole && uri.host.isNotEmpty);
    if (!isPage) return null;
    return !isWhole && isAtHome(uri) ? uri.replace(scheme: 'http') : uri;
  }

  /// Whether the page is on a device of the user.
  bool get isHome => switch (url) {
    final url? => isAtHome(url),
    null => false,
  };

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
    TriggerKind.page => url != null && (!isHome || agreesToHome),
    TriggerKind.file => path.trim().isNotEmpty,
    TriggerKind.arrive ||
    TriggerKind.leave ||
    TriggerKind.both => coordinates != null,
    TriggerKind.after => routineId != null,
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
        isHome: isHome && agreesToHome,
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
      TriggerKind.arrive ||
      TriggerKind.leave ||
      TriggerKind.both => PlaceCrosses(
        name: placeName.trim(),
        latitude: latitude,
        longitude: longitude,
        radius: radius,
        way: switch (kind) {
          TriggerKind.arrive => PlaceWay.arrive,
          TriggerKind.leave => PlaceWay.leave,
          _ => PlaceWay.both,
        },
      ),
      TriggerKind.charger => const ChargingBegins(),
      TriggerKind.webhook => const WebhookCalls(),
      TriggerKind.after => RoutineEnds(routineId ?? '', name: routineName),
    };
  }

  TriggerDraft copyWith({
    TriggerKind? kind,
    String? address,
    bool? agreesToHome,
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
    ({String id, String name})? Function()? before,
  }) => TriggerDraft(
    kind: kind ?? this.kind,
    address: address ?? this.address,
    agreesToHome:
        agreesToHome ??
        (this.agreesToHome && (address == null || address == this.address)),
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
    routineId: before == null ? routineId : before()?.id,
    routineName: before == null ? routineName : before()?.name,
  );

  Object get _identity => (
    kind,
    address,
    agreesToHome,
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
    routineId,
  );

  @override
  bool operator ==(Object other) =>
      other is TriggerDraft && other._identity == _identity;

  @override
  int get hashCode => _identity.hashCode;
}

/// The routines that one of [agentId] can wait for: all but itself and those
/// that wait for it.
List<Routine> possiblyBefore(
  List<Routine> routines, {
  required String? agentId,
  required String? routineId,
}) {
  final after = {?routineId};
  // Each round finds those that follow the ones found before.
  var known = -1;
  while (known != after.length) {
    known = after.length;
    for (final routine in routines) {
      if (routine.timing
          case RunOnEvent(trigger: RoutineEnds(routineId: final before))
          when after.contains(before)) {
        after.add(routine.id);
      }
    }
  }
  return [
    for (final routine in routines)
      if (routine.agentId == agentId && !after.contains(routine.id)) routine,
  ];
}
