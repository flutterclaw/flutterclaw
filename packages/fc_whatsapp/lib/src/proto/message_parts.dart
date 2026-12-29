import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'message_context.dart';
import 'proto_reader.dart';
import 'proto_writer.dart';

/// A text that needs more than its letters: an answer, mentions, or a link with
/// what lies behind it.
@immutable
final class ExtendedText {
  const ExtendedText({
    this.text,
    this.link,
    this.linkTitle,
    this.linkDescription,
    this.context,
  });

  factory ExtendedText.read(ProtoReader reader) {
    String? text;
    String? link;
    String? linkTitle;
    String? linkDescription;
    ContextInfo? context;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          text = reader.text();
        case 2:
          link = reader.text();
        case 5:
          linkDescription = reader.text();
        case 6:
          linkTitle = reader.text();
        case 17:
          context = ContextInfo.read(reader.message());
      }
    }
    return ExtendedText(
      text: text,
      link: link,
      linkTitle: linkTitle,
      linkDescription: linkDescription,
      context: context,
    );
  }

  final String? text;

  /// The link in [text] that the preview is about.
  final String? link;
  final String? linkTitle;
  final String? linkDescription;
  final ContextInfo? context;

  Uint8List toBytes() =>
      (ProtoWriter()
            ..text(1, text)
            ..text(2, link)
            ..text(5, linkDescription)
            ..text(6, linkTitle)
            ..bytes(17, context?.toBytes()))
          .toBytes();
}

/// A place, or where somebody is while they share it.
@immutable
final class LocationPart {
  const LocationPart({
    this.latitude,
    this.longitude,
    this.name,
    this.address,
    this.url,
    this.caption,
    this.isLive = false,
    this.context,
  });

  factory LocationPart.read(ProtoReader reader, {required bool isLive}) {
    double? latitude;
    double? longitude;
    String? name;
    String? address;
    String? url;
    String? caption;
    ContextInfo? context;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          latitude = reader.float64();
        case 2:
          longitude = reader.float64();
        case 3 when !isLive:
          name = reader.text();
        case 4 when !isLive:
          address = reader.text();
        case 5 when !isLive:
          url = reader.text();
        case 6 when isLive:
          caption = reader.text();
        case 11 when !isLive:
          caption = reader.text();
        case 17:
          context = ContextInfo.read(reader.message());
      }
    }
    return LocationPart(
      latitude: latitude,
      longitude: longitude,
      name: name,
      address: address,
      url: url,
      caption: caption,
      isLive: isLive,
      context: context,
    );
  }

  final double? latitude;
  final double? longitude;
  final String? name;
  final String? address;
  final String? url;
  final String? caption;

  /// Whether it moves. Then it has neither a [name] nor an [address].
  final bool isLive;
  final ContextInfo? context;

  Uint8List toBytes() {
    final writer = ProtoWriter()
      ..float64(1, latitude)
      ..float64(2, longitude);
    if (isLive) {
      writer.text(6, caption);
    } else {
      writer
        ..text(3, name)
        ..text(4, address)
        ..text(5, url)
        ..text(11, caption);
    }
    return (writer..bytes(17, context?.toBytes())).toBytes();
  }
}

@immutable
final class ContactPart {
  const ContactPart({this.name, this.vcard, this.context});

  factory ContactPart.read(ProtoReader reader) {
    String? name;
    String? vcard;
    ContextInfo? context;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          name = reader.text();
        case 16:
          vcard = reader.text();
        case 17:
          context = ContextInfo.read(reader.message());
      }
    }
    return ContactPart(name: name, vcard: vcard, context: context);
  }

  final String? name;
  final String? vcard;
  final ContextInfo? context;

  Uint8List toBytes() =>
      (ProtoWriter()
            ..text(1, name)
            ..text(16, vcard)
            ..bytes(17, context?.toBytes()))
          .toBytes();
}

/// Several contacts in one message.
@immutable
final class ContactList {
  const ContactList({this.name, this.contacts = const [], this.context});

  factory ContactList.read(ProtoReader reader) {
    String? name;
    final contacts = <ContactPart>[];
    ContextInfo? context;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          name = reader.text();
        case 2:
          contacts.addCapped(ContactPart.read(reader.message()), maxContacts);
        case 17:
          context = ContextInfo.read(reader.message());
      }
    }
    return ContactList(name: name, contacts: contacts, context: context);
  }

  static const maxContacts = 256;

  final String? name;
  final List<ContactPart> contacts;
  final ContextInfo? context;

  Uint8List toBytes() {
    final writer = ProtoWriter()..text(1, name);
    for (final contact in contacts) {
      writer.bytes(2, contact.toBytes());
    }
    return (writer..bytes(17, context?.toBytes())).toBytes();
  }
}

/// An emoji on another message. An empty one takes it away.
@immutable
final class ReactionPart {
  const ReactionPart({this.key, this.emoji, this.sentAt});

  factory ReactionPart.read(ProtoReader reader) {
    MessageKey? key;
    String? emoji;
    int? sentAt;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          key = MessageKey.read(reader.message());
        case 2:
          emoji = reader.text();
        case 4:
          sentAt = reader.integer();
      }
    }
    return ReactionPart(key: key, emoji: emoji, sentAt: sentAt);
  }

  final MessageKey? key;
  final String? emoji;

  /// Milliseconds since 1970.
  final int? sentAt;

  Uint8List toBytes() =>
      (ProtoWriter()
            ..bytes(1, key?.toBytes())
            ..text(2, emoji)
            ..integer(4, sentAt))
          .toBytes();
}

/// A question with answers to choose from. The votes are encrypted messages of
/// their own.
@immutable
final class PollPart {
  const PollPart({
    this.question,
    this.options = const [],
    this.selectable,
    this.context,
  });

  factory PollPart.read(ProtoReader reader) {
    String? question;
    final options = <String>[];
    int? selectable;
    ContextInfo? context;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 2:
          question = reader.text();
        case 3:
          final option = reader.message();
          while (option.moveNext()) {
            if (option.field == 1) options.addCapped(option.text(), maxOptions);
          }
        case 4:
          selectable = reader.uint32();
        case 5:
          context = ContextInfo.read(reader.message());
      }
    }
    return PollPart(
      question: question,
      options: options,
      selectable: selectable,
      context: context,
    );
  }

  static const maxOptions = 64;

  final String? question;
  final List<String> options;

  /// How many answers one person may choose. 0 is any number.
  final int? selectable;
  final ContextInfo? context;

  Uint8List toBytes() {
    final writer = ProtoWriter()..text(2, question);
    for (final option in options) {
      writer.bytes(3, (ProtoWriter()..text(1, option)).toBytes());
    }
    return (writer
          ..integer(4, selectable)
          ..bytes(5, context?.toBytes()))
        .toBytes();
  }
}
