import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'message_context.dart';
import 'message_parts.dart';
import 'proto_reader.dart';
import 'proto_writer.dart';

/// An invitation to a group.
@immutable
final class GroupInvitePart {
  const GroupInvitePart({
    this.group,
    this.code,
    this.expiresAt,
    this.groupName,
    this.caption,
    this.context,
  });

  factory GroupInvitePart.read(ProtoReader reader) {
    String? group;
    String? code;
    int? expiresAt;
    String? groupName;
    String? caption;
    ContextInfo? context;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          group = reader.text();
        case 2:
          code = reader.text();
        case 3:
          expiresAt = reader.integer();
        case 4:
          groupName = reader.text();
        case 6:
          caption = reader.text();
        case 7:
          context = ContextInfo.read(reader.message());
      }
    }
    return GroupInvitePart(
      group: group,
      code: code,
      expiresAt: expiresAt,
      groupName: groupName,
      caption: caption,
      context: context,
    );
  }

  final String? group;
  final String? code;

  /// Seconds since 1970.
  final int? expiresAt;
  final String? groupName;
  final String? caption;
  final ContextInfo? context;

  Uint8List toBytes() =>
      (ProtoWriter()
            ..text(1, group)
            ..text(2, code)
            ..integer(3, expiresAt)
            ..text(4, groupName)
            ..text(6, caption)
            ..bytes(7, context?.toBytes()))
          .toBytes();
}

/// Something that takes place at a time, to which people say whether they come.
@immutable
final class EventPart {
  const EventPart({
    this.name,
    this.description,
    this.location,
    this.joinLink,
    this.startsAt,
    this.endsAt,
    this.isCanceled,
    this.context,
  });

  factory EventPart.read(ProtoReader reader) {
    String? name;
    String? description;
    LocationPart? location;
    String? joinLink;
    int? startsAt;
    int? endsAt;
    bool? isCanceled;
    ContextInfo? context;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          context = ContextInfo.read(reader.message());
        case 2:
          isCanceled = reader.boolean();
        case 3:
          name = reader.text();
        case 4:
          description = reader.text();
        case 5:
          location = LocationPart.read(reader.message(), isLive: false);
        case 6:
          joinLink = reader.text();
        case 7:
          startsAt = reader.integer();
        case 8:
          endsAt = reader.integer();
      }
    }
    return EventPart(
      name: name,
      description: description,
      location: location,
      joinLink: joinLink,
      startsAt: startsAt,
      endsAt: endsAt,
      isCanceled: isCanceled,
      context: context,
    );
  }

  final String? name;
  final String? description;
  final LocationPart? location;
  final String? joinLink;

  /// Seconds since 1970.
  final int? startsAt;
  final int? endsAt;
  final bool? isCanceled;
  final ContextInfo? context;

  Uint8List toBytes() =>
      (ProtoWriter()
            ..bytes(1, context?.toBytes())
            ..boolean(2, isCanceled)
            ..text(3, name)
            ..text(4, description)
            ..bytes(5, location?.toBytes())
            ..text(6, joinLink)
            ..integer(7, startsAt)
            ..integer(8, endsAt))
          .toBytes();
}
