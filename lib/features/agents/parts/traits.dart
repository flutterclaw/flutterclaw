import 'package:flutter/foundation.dart' show immutable;

import '../../../app/look/toolsets.dart';
import '../../../local/this_phone.dart';
import 'opening.dart';
import 'skill_shelf.dart';

/// How much there is of everything that makes up an agent of this phone, for the
/// rows that lead to it. A part that cannot be read is null: the page behind the
/// row says why.
@immutable
final class AgentTraits {
  const AgentTraits({
    this.soul,
    this.skills,
    this.memories,
    this.files,
    this.tools,
  });

  static Future<AgentTraits> read(PhoneAgents home, String agentId) async {
    Future<T?> part<T>(Future<T> Function() read) async {
      try {
        return await read();
      } on Exception {
        return null;
      }
    }

    final (soul, skills, about, notes, files, tools) = await (
      part(() => home.readDocument(agentId, AgentDocument.soul)),
      part(() => home.skills(agentId)),
      part(() => home.memories(agentId, AgentDocument.user)),
      part(() => home.memories(agentId, AgentDocument.memory)),
      part(() => home.files(agentId, '.')),
      part(() => home.tools(agentId)),
    ).wait;
    return AgentTraits(
      soul: soul == null ? null : openingOf(soul),
      skills: skills?.where((skill) => skill.isReady).length,
      memories: about == null || notes == null
          ? null
          : about.entries.length + notes.entries.length,
      files: files?.length,
      tools: tools?.sets
          .map((set) => set.id)
          .where((id) => id != discoveryToolset)
          .toSet(),
    );
  }

  /// How the text about its character begins. Empty when there is none.
  final String? soul;

  /// Those that are on and work here.
  final int? skills;
  final int? memories;

  /// In the first folder.
  final int? files;

  /// Ids of all sets of tools, also of those that are off.
  final Set<String>? tools;
}
