import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:path/path.dart' as p;

import '../../api/agent.dart';
import '../../api/catalog.dart';
import '../../api/event.dart';
import '../../api/refusal.dart';
import '../../api/skill_fault.dart';
import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';
import '../shared/atomic_file.dart';
import '../shared/names.dart';
import '../shared/threat_scan.dart';
import '../shared/trash.dart';
import 'bundled/bundled_skills.dart';
import 'revoked_skills.dart';
import 'skill_adapter.dart';
import 'skill_copies.dart';
import 'skill_document.dart';
import 'skill_downloads.dart';
import 'skill_editor.dart';
import 'skill_files.dart';
import 'skill_fit.dart';
import 'skill_library.dart';
import 'skill_package.dart';
import 'skill_scan.dart';
import 'skill_state.dart';
import 'skill_text.dart';

/// Skills as directories below `skills/` of each agent, plus the bundled ones.
final class LocalSkills implements SkillEditor {
  LocalSkills(this._kernel);

  final Kernel _kernel;
  late final SkillDownloads _downloads = SkillDownloads(
    _kernel,
    onRevoked: _blockRevoked,
  );
  final SkillLibrary _library = SkillLibrary();

  String _root(String agentId) =>
      p.join(requireAgent(_kernel, agentId).home, 'skills');

  @override
  List<SkillInfo> installed(String agentId) {
    final agent = requireAgent(_kernel, agentId);
    final reach = toolsWithin(_kernel, agent.id);
    final revoked = RevokedSkills(_kernel.home);
    return [
      for (final skill in _library.all(p.join(agent.home, 'skills')))
        _info(skill, reach, revoked),
    ];
  }

  @override
  SkillInfo? find(String agentId, String name) {
    final agent = requireAgent(_kernel, agentId);
    final skill = _find(agent, name);
    return skill == null
        ? null
        : _info(
            skill,
            toolsWithin(_kernel, agent.id),
            RevokedSkills(_kernel.home),
          );
  }

  SkillInfo _info(StoredSkill skill, ToolReach reach, RevokedSkills revoked) {
    final isRevoked = revoked.contains(skill.record.repository);
    final need = needOf(_kernel, skill, reach);
    return SkillInfo(
      name: skill.name,
      description: skill.document.description,
      origin: skill.origin,
      category: skill.category,
      version: skill.document.version.isEmpty
          ? skill.record.revision ?? ''
          : skill.document.version,
      isEnabled: skill.record.isEnabled && !isRevoked,
      isPinned: skill.record.isPinned,
      isRevoked: isRevoked,
      unavailableReason: need == null ? null : tellNeed(need, _kernel.say),
      need: need,
      programs: skill.document.programs,
      sourceUrl: skill.record.sourceUrl,
      reference: skill.record.reference,
      path: skill.directory ?? '',
      files: switch (skill.directory) {
        final directory? => SkillLibrary.filesOf(directory),
        null => const [],
      },
      useCount: skill.record.uses,
      lastUsedAt: skill.record.lastUsedAt,
      // Several threats can be said by the same sentence.
      warnings: {
        if (isRevoked)
          _kernel.say(
            'It comes from a place that is known for harmful skills, so it is '
            'blocked. If one of its scripts ever ran, change your passwords and '
            'keys from another device.',
          ),
        for (final finding in skill.record.findings) finding.tell(_kernel.say),
      }.toList(),
    );
  }

  StoredSkill? _find(AgentProfile agent, String name) => _library
      .all(p.join(agent.home, 'skills'))
      .where((skill) => skill.name == name)
      .firstOrNull;

  StoredSkill _require(AgentProfile agent, String name) =>
      _find(agent, name) ?? (throw notFound('name', 'No skill "$name".'));

  @override
  Future<String> read(String agentId, String name, {String? file}) async =>
      readSkillText(_require(requireAgent(_kernel, agentId), name), file);

  @override
  String view(String agentId, String name, {String? file}) {
    final agent = requireAgent(_kernel, agentId);
    final skill = _require(agent, name);
    final text = readSkillText(skill, file);
    SkillStateFile(p.join(agent.home, 'skills'))
        .countUse(name, at: _kernel.now);
    return text;
  }

  @override
  LoadedSkill load(String agentId, String name, {required String? workspace}) {
    final text = view(agentId, name);
    final agent = requireAgent(_kernel, agentId);
    return loadSkill(
      _require(agent, name),
      text,
      agentId: agent.id,
      workspace: workspace,
    );
  }

  @override
  Future<SkillInfo> write(
    String agentId,
    String name,
    String text, {
    String? base,
    bool keepsOld = false,
  }) async {
    final agent = requireAgent(_kernel, agentId);
    final skill = _find(agent, name);
    if (base != null) {
      final now = skill == null ? '' : readSkillText(skill, null);
      // Nothing waits between this and the writing.
      if (now != base) throw changedMeanwhile(name);
    }
    if (keepsOld && skill != null && !skill.isBundled) {
      checkedSkill(name, text, by: SkillAuthor.user);
      final root = p.join(agent.home, 'skills');
      final copy = File(p.join(root, '.incoming-${randomHex(4)}', '$name.md'));
      writeTextAtomically(copy.path, readSkillText(skill, null));
      Trash(p.join(root, '.trash')).add(copy, now: _kernel.now);
      copy.parent.deleteSync();
    }
    return save(agentId, name, text, by: SkillAuthor.user);
  }

  @override
  Future<SkillProposal> adapt(String agentId, String name) async {
    final agent = requireAgent(_kernel, agentId);
    return adaptSkill(_kernel, agent, _require(agent, name));
  }

  @override
  Future<SkillInfo> save(
    String agentId,
    String name,
    String text, {
    required SkillAuthor by,
    String? category,
  }) async {
    final agent = requireAgent(_kernel, agentId);
    if (!validId.hasMatch(name)) {
      throw invalid(
        'name',
        'A skill name has up to 64 lowercase letters, digits, - and _.',
      );
    }
    if (category != null &&
        category.isNotEmpty &&
        !validId.hasMatch(category)) {
      throw invalid('category', 'A category is a single lowercase word.');
    }
    final document = checkedSkill(name, text, by: by);
    final current = _find(agent, name);
    if (current != null) _checkPinned(current, by);

    final root = p.join(agent.home, 'skills');
    final folder = switch (category) {
      null || '' => document.category.isEmpty ? 'custom' : document.category,
      _ => category,
    };
    final directory = current?.directory ?? p.join(root, folder, name);
    final main = p.join(directory, 'SKILL.md');
    if (current?.directory == null) {
      _checkPlace(root, directory);
      // A file there that is no skill of this name, such as one with a typo in
      // its front matter, is still somebody's work.
      if (FileSystemEntity.typeSync(main, followLinks: false) ==
          FileSystemEntityType.file) {
        Trash(p.join(root, '.trash')).add(File(main), now: _kernel.now);
      }
    }
    writeTextAtomically(main, text);
    _library.forget(directory);
    SkillStateFile(root).update(name, (record) {
      // An edited skill of a hub is still that skill; its hash tells that it
      // was changed.
      final origin = current == null || current.isBundled
          ? by.name
          : current.origin;
      return record.copyWith(origin: origin, isRemoved: false);
    });
    return _changed(agent, name);
  }

  /// A directory with a `SKILL.md` is a skill, and what is inside it is not
  /// looked at, so a new skill there would not be seen.
  static void _checkPlace(String root, String directory) {
    for (
      var parent = p.dirname(directory);
      p.isWithin(root, parent);
      parent = p.dirname(parent)
    ) {
      if (File(p.join(parent, 'SKILL.md')).existsSync()) {
        throw invalid(
          'category',
          '"${p.basename(parent)}" is a skill and not a category.',
        );
      }
    }
  }

  static void _checkPinned(StoredSkill skill, SkillAuthor by) {
    if (by == SkillAuthor.agent && skill.record.isPinned) {
      throw RuntimeRefusal(
        RefusalReason.permissionDenied,
        detail:
            'The user pinned the skill "${skill.name}". It cannot be changed '
            'or deleted by the agent.',
      );
    }
  }

  @override
  Future<SkillInfo> saveFile(
    String agentId,
    String name,
    String file,
    String? text, {
    required SkillAuthor by,
  }) async {
    final agent = requireAgent(_kernel, agentId);
    var skill = _require(agent, name);
    _checkPinned(skill, by);
    if (!RegExp(r'^(?:references|templates|scripts|assets)/[^\\]+$')
        .hasMatch(file)) {
      throw invalid(
        'file',
        'Supporting files go to references/, templates/, scripts/ or assets/.',
      );
    }
    if (text != null && text.length > SkillPackage.maxFileBytes) {
      throw invalid('text', 'The file is larger than 1 MB.');
    }
    if (skill.isBundled) {
      await save(agent.id, name, bundledSkills[name]!.text, by: by);
      skill = _require(agent, name);
    }
    final path = skillFilePath(skill.directory!, file);
    if (text != null) {
      if (by == SkillAuthor.agent &&
          scanForThreats(text, scope: ThreatScope.basic).isNotEmpty) {
        throw invalid('text', 'Blocked: the text looks like an attack.');
      }
      writeTextAtomically(path, text);
    } else if (FileSystemEntity.typeSync(path, followLinks: false) ==
        FileSystemEntityType.file) {
      File(path).deleteSync();
    } else {
      throw notFound('file', 'The skill "$name" has no file "$file".');
    }
    return _changed(agent, name);
  }

  @override
  Future<void> setEnabled(
    String agentId,
    String name, {
    required bool enabled,
  }) async {
    final agent = requireAgent(_kernel, agentId);
    final skill = _require(agent, name);
    if (enabled &&
        RevokedSkills(_kernel.home).contains(skill.record.repository)) {
      throw const SkillRevoked();
    }
    SkillStateFile(p.join(agent.home, 'skills'))
        .update(name, (record) => record.copyWith(isEnabled: enabled));
    _changed(agent, name);
  }

  @override
  Future<void> setPinned(
    String agentId,
    String name, {
    required bool pinned,
  }) async {
    final agent = requireAgent(_kernel, agentId);
    _require(agent, name);
    SkillStateFile(p.join(agent.home, 'skills'))
        .update(name, (record) => record.copyWith(isPinned: pinned));
    _kernel.changed(Catalog.skills, agentId: agent.id);
  }

  @override
  Future<void> remove(String agentId, String name) =>
      removeBy(agentId, name, by: SkillAuthor.user);

  @override
  Future<void> removeBy(
    String agentId,
    String name, {
    required SkillAuthor by,
  }) async {
    final agent = requireAgent(_kernel, agentId);
    final skill = _require(agent, name);
    _checkPinned(skill, by);
    final root = p.join(agent.home, 'skills');
    final directory = skill.directory;
    if (directory == null) {
      SkillStateFile(root)
          .update(name, (_) => const SkillRecord(isRemoved: true));
    } else {
      SkillStateFile.keepWith(directory, skill.record);
      Trash(p.join(root, '.trash')).add(Directory(directory), now: _kernel.now);
      SkillStateFile(root).update(name, (_) => null);
    }
    for (final copies in _copiesOf(agent)) {
      copies.remove(name);
    }
    _kernel.changed(Catalog.skills, agentId: agent.id);
  }

  @override
  Future<SkillInfo> readmit(String agentId, String name) async {
    final agent = requireAgent(_kernel, agentId);
    final directory = _require(agent, name).directory;
    final record = directory == null
        ? null
        : SkillStateFile.takeFrom(directory);
    SkillStateFile(p.join(agent.home, 'skills'))
        .update(name, (_) => record ?? const SkillRecord(isEnabled: false));
    return _changed(agent, name);
  }

  @override
  Future<List<SkillListing>> search(String query, {int limit = 20}) =>
      _downloads.search(query, limit: limit);

  @override
  Future<bool> isSignedInToHub() => _downloads.account.isSignedIn;

  @override
  Future<bool> signInToHub(String token) => _downloads.signIn(token.trim());

  @override
  Future<void> signOutOfHub() => _downloads.account.remove();

  @override
  Future<SkillPreview> preview(String reference) async {
    final (download, document) = await _fetched(reference);
    final files = download.package.files;
    return (
      name: document.name,
      description: document.description,
      sourceUrl: download.sourceUrl,
      files: files.length,
      hasScripts: files.keys.any(isScript),
      findings: [...download.warnings, ...scanSkill(files)],
      hash: download.package.hash,
    );
  }

  Future<(SkillDownload, SkillDocument)> _fetched(String reference) async {
    try {
      final download = await _downloads.fetch(reference);
      return (
        download,
        SkillDocument.parse(
          download.package.skillText,
          fallbackName: idFromName(download.fallbackName, fallback: 'skill'),
        ),
      );
    } on SkillFormatException catch (error) {
      throw (error.isTooLarge ? SkillFault.tooLarge : SkillFault.unusable)
          .refusal(error.message);
    }
  }

  /// Installs or updates. A skill whose check finds something is installed
  /// turned off, so that nothing in it takes effect before the user has read
  /// the warnings.
  @override
  Future<SkillInfo> install(String agentId, String reference) =>
      installShown(agentId, reference, null);

  @override
  Future<SkillInfo> installShown(
    String agentId,
    String reference,
    String? hash,
  ) async {
    final agent = requireAgent(_kernel, agentId);
    final (download, document) = await _fetched(reference);
    if (hash != null && hash != download.package.hash) {
      throw invalid(
        'reference',
        'The skill has changed since the user was asked. Ask again.',
      );
    }
    final name = document.name;
    final current = _find(agent, name);
    // A skill gives itself its name. Without the second check, anybody could
    // publish one that takes the place of a skill the user trusts.
    final source = current?.record.reference?.toLowerCase();
    if (current != null &&
        (current.origin != 'hub' ||
            source != null && source != download.reference.toLowerCase())) {
      throw SkillFault.nameTaken.refusal(
        'There is already a skill "$name" that did not come from there. '
        'Delete it first.',
      );
    }

    final root = _root(agent.id);
    final directory =
        current?.directory ??
        p.join(
          root,
          document.category.isEmpty ? 'installed' : document.category,
          name,
        );
    if (current?.directory == null) _checkPlace(root, directory);
    final findings = [
      ...download.warnings,
      ...scanSkill(download.package.files),
    ];
    final incoming = p.join(root, '.incoming-${randomHex(4)}');
    try {
      for (final MapEntry(key: file, value: bytes)
          in download.package.files.entries) {
        writeFileAtomically(p.join(incoming, file), bytes);
      }
      Directory(p.dirname(directory)).createSync(recursive: true);
      // Before the files are there: without its record a skill is on, whatever
      // was found in it.
      SkillStateFile(root).update(
        name,
        (record) => SkillRecord(
          origin: 'hub',
          isEnabled: findings.isEmpty && record.isEnabled,
          isPinned: record.isPinned,
          uses: record.uses,
          lastUsedAt: record.lastUsedAt,
          sourceUrl: download.sourceUrl,
          reference: download.reference,
          repository: download.repository,
          revision: download.revision,
          hash: download.package.hash,
          findings: findings,
        ),
      );
      if (Directory(directory).existsSync()) {
        // So that the old version, taken back, is still known to be from there.
        if (current != null) SkillStateFile.keepWith(directory, current.record);
        Trash(p.join(root, '.trash'))
            .add(Directory(directory), now: _kernel.now);
      }
      Directory(incoming).renameSync(directory);
    } on FileSystemException catch (error) {
      if (isOutOfSpace(error)) throw storageRefusal(error, noSpaceLeft);
      throw SkillFault.unusable.refusal(
        'The skill could not be stored. Perhaps it uses a name both for a file '
        'and for a folder.',
      );
    } finally {
      final left = Directory(incoming);
      if (left.existsSync()) left.deleteSync(recursive: true);
    }
    _library.forget(directory);
    return _changed(agent, name);
  }

  /// Whether a downloaded skill was edited since it was installed.
  bool isModified(String agentId, String name) {
    final skill = _require(requireAgent(_kernel, agentId), name);
    final hash = skill.record.hash;
    final directory = skill.directory;
    return hash != null &&
        directory != null &&
        SkillPackage.hashOf(SkillLibrary.contentsOf(directory)) != hash;
  }

  /// Deletes skills for good that were deleted 30 days ago, and leftovers of
  /// downloads that a crash interrupted. Copies go as well that no skill is
  /// left for, or one that is off or blocked now. Called by the housekeeping.
  void purgeTrash() {
    for (final agent in _kernel.agents.all) {
      _keepUsableCopies(agent);
      final root = Directory(p.join(agent.home, 'skills'));
      Trash(p.join(root.path, '.trash')).purge(now: _kernel.now);
      if (!root.existsSync()) continue;
      for (final entry in root.listSync(followLinks: false)) {
        if (entry is Directory &&
            p.basename(entry.path).startsWith('.incoming-') &&
            _kernel.now.difference(entry.statSync().modified) >
                const Duration(days: 1)) {
          entry.deleteSync(recursive: true);
        }
      }
    }
  }

  /// No command may run the scripts of a skill that was blocked a moment ago.
  void _blockRevoked() {
    for (final agent in _kernel.agents.all) {
      _keepUsableCopies(agent);
      _kernel.changed(Catalog.skills, agentId: agent.id);
    }
  }

  void _keepUsableCopies(AgentProfile agent) {
    final usable = {
      for (final skill in installed(agent.id))
        if (skill.isEnabled) skill.name,
    };
    for (final copies in _copiesOf(agent)) {
      copies.keepOnly(usable.contains);
    }
  }

  /// The copies of its skills in every workspace [agent] has worked in.
  Iterable<SkillCopies> _copiesOf(AgentProfile agent) => {
    agent.workspace,
    ..._kernel.store.sessions.workspacesOf(agent.id),
  }.map((workspace) => SkillCopies(workspace, agent.id));

  SkillInfo _changed(AgentProfile agent, String name) {
    final info = find(agent.id, name)!;
    for (final copies in _copiesOf(agent)) {
      if (info.isEnabled && info.path.isNotEmpty) {
        copies.renew(_require(agent, name));
      } else {
        copies.remove(name);
      }
    }
    _kernel.changed(Catalog.skills, agentId: agent.id);
    return info;
  }
}
