import 'package:fc_core/fc_core.dart';

import '../json_fields.dart';

/// A profile of the server: an agent with its own home, model and chats.
final class HermesProfile {
  const HermesProfile({
    required this.name,
    this.displayName,
    this.description,
    this.isDefault = false,
    this.model,
    this.provider,
    this.skillCount = 0,
    this.path,
    this.lastSession,
    this.raw = const {},
  });

  factory HermesProfile.fromJson(JsonMap json) => HermesProfile(
    name: json.requireStr('name'),
    displayName: json.text('display_name') ?? json.text('bot_title'),
    description: json.text('description'),
    isDefault: json.flag('is_default'),
    model: json.text('model'),
    provider: json.text('provider'),
    skillCount: json.integer('skill_count') ?? 0,
    path: json.text('path'),
    lastSession: switch (json.object('last_session')) {
      final last? when last.text('id') != null => HermesProfileActivity(
        sessionId: last.text('resolved_id') ?? last.requireStr('id'),
        title: last.text('title'),
        preview: last.text('preview'),
        lastActiveAt: last.epoch('last_active'),
      ),
      _ => null,
    },
    raw: json,
  );

  /// The id sent as `profile`; the main one is `default`.
  final String name;
  final String? displayName;
  final String? description;
  final bool isDefault;
  final String? model;
  final String? provider;
  final int skillCount;
  final String? path;
  final HermesProfileActivity? lastSession;
  final JsonMap raw;

  String get label => displayName ?? name;
}

/// The latest chat of a profile.
final class HermesProfileActivity {
  const HermesProfileActivity({
    required this.sessionId,
    this.title,
    this.preview,
    this.lastActiveAt,
  });

  final String sessionId;
  final String? title;
  final String? preview;
  final DateTime? lastActiveAt;
}
