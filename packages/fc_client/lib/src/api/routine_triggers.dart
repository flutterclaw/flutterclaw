import 'package:meta/meta.dart';

/// Something that makes a routine run, other than the time.
@immutable
sealed class RoutineTrigger {
  const RoutineTrigger();

  /// Tells two triggers apart.
  Object get _identity;

  @override
  bool operator ==(Object other) =>
      other is RoutineTrigger && other._identity == _identity;

  @override
  int get hashCode => _identity.hashCode;
}

/// Something the phone looks at again and again. It asks no model before there
/// is a difference.
sealed class LookingTrigger extends RoutineTrigger {
  const LookingTrigger({required this.every, this.text});

  final Duration every;

  /// Only new lines with this text in them count. Null for every change.
  final String? text;
}

final class PageChanges extends LookingTrigger {
  const PageChanges(
    this.url, {
    required super.every,
    super.text,
    this.isHome = false,
  });

  final String url;

  /// Whether the user agreed to [url] although it is in their own network.
  final bool isHome;

  @override
  Object get _identity => ('page', url, every, text, isHome);
}

final class FileChanges extends LookingTrigger {
  const FileChanges(this.path, {required super.every, super.text});

  /// In the workspace of the agent.
  final String path;

  @override
  Object get _identity => ('file', path, every, text);
}

/// An email comes to the inbox of the owner of the machine.
final class MailComes extends LookingTrigger {
  const MailComes({required super.every, this.account, this.from, super.text});

  /// The address of the account, or null for the first one.
  final String? account;

  /// A part of the name or address of whoever writes, or null for anybody. The
  /// [text] has to be in the subject.
  final String? from;

  @override
  Object get _identity => ('mail', account, from, every, text);
}

/// A program calls the address of the routine.
final class WebhookCalls extends RoutineTrigger {
  const WebhookCalls();

  @override
  Object get _identity => 'webhook';
}

final class MessageComes extends RoutineTrigger {
  const MessageComes({this.channel, this.chat, this.text});

  /// Id of the messenger, or null for any.
  final String? channel;

  /// Id of a conversation there, or null for any.
  final String? chat;

  /// What the message has to contain, or null for every message.
  final String? text;

  @override
  Object get _identity => ('message', channel, chat, text);
}

/// Which way over the border of a place counts.
enum PlaceWay { arrive, leave, both }

final class PlaceCrosses extends RoutineTrigger {
  const PlaceCrosses({
    required this.name,
    required this.latitude,
    required this.longitude,
    required this.radius,
    this.way = PlaceWay.arrive,
  });

  /// May be empty.
  final String name;
  final double latitude;
  final double longitude;

  /// In meters.
  final double radius;
  final PlaceWay way;

  @override
  Object get _identity => ('place', name, latitude, longitude, radius, way);
}

final class ChargingBegins extends RoutineTrigger {
  const ChargingBegins();

  @override
  Object get _identity => 'charger';
}

/// Another routine of the same agent ended well.
final class RoutineEnds extends RoutineTrigger {
  const RoutineEnds(this.routineId, {this.name});

  final String routineId;

  /// What the other routine is called now, when it is known.
  final String? name;

  @override
  Object get _identity => ('after', routineId);
}

/// What a machine knows about the trigger of a routine.
@immutable
final class TriggerNews {
  const TriggerNews({
    this.lookedAt,
    this.changedAt,
    this.problem,
    this.hasKey = false,
  });

  final DateTime? lookedAt;

  /// When something happened last.
  final DateTime? changedAt;

  /// Why nothing can be noticed at the moment, in the words of the machine.
  final String? problem;

  /// Whether a webhook has a key. Without one nothing can come in.
  final bool hasKey;
}
