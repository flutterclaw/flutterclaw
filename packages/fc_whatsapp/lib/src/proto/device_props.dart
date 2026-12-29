import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'proto_reader.dart';
import 'proto_writer.dart';
import 'version_numbers.dart';

/// How the device appears in the list of linked devices, and how much of the
/// past it wants.
@immutable
final class DeviceProps {
  const DeviceProps({
    this.os,
    this.version = const [],
    this.platform,
    this.wantsFullHistory,
    this.history,
  });

  factory DeviceProps.read(ProtoReader reader) {
    String? os;
    var version = const <int>[];
    int? platform;
    bool? wantsFullHistory;
    HistoryConfig? history;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          os = reader.text();
        case 2:
          version = readVersion(reader.message());
        case 3:
          platform = reader.integer();
        case 4:
          wantsFullHistory = reader.boolean();
        case 5:
          history = HistoryConfig.read(reader.message());
      }
    }
    return DeviceProps(
      os: os,
      version: version,
      platform: platform,
      wantsFullHistory: wantsFullHistory,
      history: history,
    );
  }

  /// A value for [platform].
  static const chrome = 1;

  final String? os;
  final List<int> version;
  final int? platform;
  final bool? wantsFullHistory;
  final HistoryConfig? history;

  Uint8List toBytes() =>
      (ProtoWriter()
            ..text(1, os)
            ..bytes(2, version.isEmpty ? null : writeVersion(version))
            ..integer(3, platform)
            ..boolean(4, wantsFullHistory)
            ..bytes(5, history?.toBytes()))
          .toBytes();
}

/// What the phone of the owner may put into the history that it sends. The
/// abilities are the numbers of the fields that WhatsApp Web sets to true or
/// false.
@immutable
final class HistoryConfig {
  const HistoryConfig({
    this.fullDays,
    this.fullMegabytes,
    this.quotaMegabytes,
    this.recentDays,
    this.abilities = const {},
  });

  factory HistoryConfig.read(ProtoReader reader) {
    int? fullDays;
    int? fullMegabytes;
    int? quotaMegabytes;
    int? recentDays;
    final abilities = <int, bool>{};
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          fullDays = reader.uint32();
        case 2:
          fullMegabytes = reader.uint32();
        case 3:
          quotaMegabytes = reader.uint32();
        case 5:
          recentDays = reader.uint32();
        case 4 || >= 6 && <= 18:
          abilities[reader.field] = reader.boolean();
      }
    }
    return HistoryConfig(
      fullDays: fullDays,
      fullMegabytes: fullMegabytes,
      quotaMegabytes: quotaMegabytes,
      recentDays: recentDays,
      abilities: abilities,
    );
  }

  /// Keys of [abilities].
  static const inlineInitialPayload = 4;
  static const callLog = 6;
  static const botChats = 7;
  static const groupReactionsAndPolls = 8;
  static const hostedBusinesses = 9;
  static const chunkTuning = 10;
  static const hostedGroups = 11;
  static const fbidBotChats = 12;
  static const messageAssociation = 14;
  static const groupHistory = 15;

  final int? fullDays;
  final int? fullMegabytes;
  final int? quotaMegabytes;
  final int? recentDays;
  final Map<int, bool> abilities;

  Uint8List toBytes() {
    final writer = ProtoWriter()
      ..integer(1, fullDays)
      ..integer(2, fullMegabytes)
      ..integer(3, quotaMegabytes)
      ..boolean(4, abilities[inlineInitialPayload])
      ..integer(5, recentDays);
    for (var field = 6; field <= 18; field++) {
      writer.boolean(field, abilities[field]);
    }
    return writer.toBytes();
  }
}
