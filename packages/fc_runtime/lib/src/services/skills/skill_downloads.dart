import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import '../../api/catalog.dart';
import '../../api/event.dart';
import '../../api/host.dart';
import '../../api/refusal.dart';
import '../../kernel/kernel.dart';
import '../shared/text.dart';
import 'revoked_skills.dart';
import 'skill_http.dart';
import 'skill_hub_account.dart';
import 'skill_package.dart';
import 'skill_reference.dart';
import 'skill_scan.dart';

/// A downloaded skill and where it came from.
@immutable
final class SkillDownload {
  const SkillDownload({
    required this.package,
    required this.reference,
    required this.sourceUrl,
    required this.revision,
    required this.fallbackName,
    this.repository,
    this.warnings = const [],
  });

  final SkillPackage package;
  final String reference;
  final String sourceUrl;

  /// Version of the hub, or commit.
  final String revision;
  final String fallbackName;

  /// The repository at GitHub that has the files, as `owner/repo`.
  final String? repository;

  /// What the hub has against it.
  final List<SkillFinding> warnings;
}

/// Finds and downloads skills from ClawHub and GitHub.
final class SkillDownloads {
  SkillDownloads(this._kernel) : _http = SkillHttp(_kernel);

  final Kernel _kernel;
  final SkillHttp _http;
  DateTime? _revokedTriedAt;

  SkillHubAccount get account => _http.account;
  Uri get _hub => _http.hub;

  /// What the hub has for [query]; what is popular when it is empty.
  Future<List<SkillListing>> search(String query, {required int limit}) async {
    final text = query.trim();
    final json = await _http.askHub(
      text.isEmpty ? '/api/v1/trending' : '/api/v1/search',
      {
        if (text.isEmpty) 'kind': 'skills' else 'q': text,
        'limit': '${limit.clamp(1, 50)}',
      },
    );
    return [
      for (final item in [...json.objects('results'), ...json.objects('items')])
        ?_listing(item, _hub),
    ].take(limit).toList();
  }

  /// Asks the hub whether it knows [token], and keeps it if so.
  Future<bool> signIn(String token) async {
    final answer = await _http.get(
      Uri.parse('${SkillHubAccount.origin}/api/v1/whoami'),
      accept: 'application/json',
      token: token,
    );
    if (const {401, 403}.contains(answer.status)) return false;
    if (answer.status != 200) {
      throw SkillHttp.problemOf(answer.status, _hub.host);
    }
    await account.save(token);
    return true;
  }

  /// Null for what this app cannot install, so that it is not offered.
  static SkillListing? _listing(JsonMap item, Uri hub) {
    final slug = item.text('slug');
    final install = item.object('install');
    if (slug == null ||
        !const {null, 'clawhub', 'skills-sh'}.contains(install?.text('kind'))) {
      return null;
    }
    final handle =
        item.text('ownerHandle') ??
        item.object('publisher')?.text('handle') ??
        item.object('owner')?.text('handle');
    final SkillReference reference;
    try {
      reference = SkillReference.parse(
        install?.text('reference') ??
            (handle == null ? slug : '@$handle/$slug'),
        hub: hub,
      );
    } on RuntimeRefusal {
      return null;
    }
    final owner =
        handle ??
        switch (reference) {
          HubSkill(:final owner) => owner,
          SkillsShSkill(:final owner) || GitHubSkill(:final owner) => owner,
        };
    return SkillListing(
      reference: '$reference',
      name: shorten(oneLine(item.text('displayName') ?? slug), 80),
      description: shorten(
        oneLine(item.text('summary') ?? item.text('description') ?? ''),
        400,
      ),
      author: owner ?? '',
      version: item.text('version') ?? '',
      isVerified: item.flag('official'),
      installCount:
          item.integer('installCount') ??
          item.object('stats')?.integer('installs') ??
          item.object('stats')?.integer('downloads'),
    );
  }

  /// Downloads what [reference] names and checks the archive.
  Future<SkillDownload> fetch(String reference) async {
    final parsed = SkillReference.parse(reference, hub: _hub);
    final lease = await _kernel.host.leases.acquire(WorkKind.transfer);
    try {
      return switch (parsed) {
        HubSkill() => await _fromHub(parsed),
        SkillsShSkill() => await _fromSkillsSh(parsed),
        GitHubSkill() => await _fromGitHub(parsed),
      };
    } finally {
      await lease.release();
    }
  }

  Future<SkillDownload> _fromHub(HubSkill skill) async {
    final base = '/api/v1/skills/${skill.slug}';
    final query = {'ownerHandle': ?skill.owner};
    final install = await _http.askHub('$base/install', query);
    if (!(install.boolean('ok') ?? true)) {
      throw downloadFailed(
        oneLine(install.text('message') ?? 'The hub refuses this skill.'),
      );
    }
    final warnings = await _verdictOf(base, query);

    final sourceUrl = _hub
        .replace(pathSegments: [?skill.owner, skill.slug])
        .toString();
    if (install.object('github') case final github?) {
      return _fromSource(
        github,
        reference: '$skill',
        sourceUrl: sourceUrl,
        fallbackName: skill.slug,
        warnings: warnings,
      );
    }
    final archive = install.object('archive');
    final version = archive?.text('version') ?? '';
    final url = switch (archive?.text('downloadUrl')) {
      final url? => _hub.resolve(url),
      null => _hub.replace(
        path: '/api/v1/download',
        queryParameters: {
          'slug': skill.slug,
          ...query,
          if (version.isNotEmpty) 'version': version,
        },
      ),
    };
    return SkillDownload(
      package: SkillPackage.fromZip(await _http.download(url)),
      reference: '$skill',
      sourceUrl: sourceUrl,
      revision: version,
      fallbackName: skill.slug,
      warnings: warnings,
    );
  }

  /// A skill of the directory skills.sh. The hub knows where it is at GitHub and
  /// has looked at exactly one commit of it, so that one is taken.
  Future<SkillDownload> _fromSkillsSh(SkillsShSkill skill) async {
    final address = [skill.owner, skill.repo, skill.slug];
    final base = '/api/v1/skills-sh/${address.join('/')}';
    final JsonMap known;
    try {
      known = await _http.askHub(base, const {});
    } on RuntimeRefusal catch (refusal) {
      if (refusal.reason != RefusalReason.notFound) rethrow;
      // It is then a skill of that repository like any other, and is not said to
      // be from the hub: what the hub has looked at is never updated from there.
      return _fromGitHub(
        GitHubSkill(owner: skill.owner, repo: skill.repo),
        name: skill.slug,
      );
    }
    final scan = known.object('clawhubScan');
    final status = scan?.text('status');
    if (!const {'clean', _suspicious}.contains(status)) {
      throw downloadFailed(
        'The hub has not found this skill to be clean'
        '${status == null ? '' : ' (${oneLine(status)})'}.',
      );
    }
    final install = await _http.askHub('$base/install', const {});
    final github = install.object('github');
    final commit = github?.text('commit');
    final reviewed = known.text('githubCommit');
    if (!(install.boolean('ok') ?? true) ||
        github == null ||
        commit == null ||
        reviewed != null && reviewed != commit) {
      throw downloadFailed(
        oneLine(
          install.text('message') ??
              'The hub does not say which files of this skill it has checked.',
        ),
      );
    }
    return _fromSource(
      github,
      reference: '$skill',
      sourceUrl: _hub
          .replace(pathSegments: ['skills-sh', ...address])
          .toString(),
      fallbackName: skill.slug,
      warnings: [
        if (status == _suspicious) SkillFinding.ofHub(scan?.text('summary')),
      ],
    );
  }

  /// What the hub leads to at GitHub, under the name it has at the hub.
  Future<SkillDownload> _fromSource(
    JsonMap github, {
    required String reference,
    required String sourceUrl,
    required String fallbackName,
    required List<SkillFinding> warnings,
  }) async {
    final [owner, repo] = switch (github.str('repo')?.split('/')) {
      [final owner, final repo] => [owner, repo],
      _ => throw downloadFailed('The hub sent an answer that makes no sense.'),
    };
    final source = await _fromGitHub(
      GitHubSkill(
        owner: owner,
        repo: repo,
        ref: github.text('commit'),
        path: (github.text('path') ?? '')
            .split('/')
            .where((part) => part.isNotEmpty && part != '.')
            .toList(),
      ),
    );
    return SkillDownload(
      package: source.package,
      reference: reference,
      sourceUrl: sourceUrl,
      revision: source.revision,
      fallbackName: fallbackName,
      warnings: warnings,
      repository: source.repository,
    );
  }

  static const String _suspicious = 'suspicious';

  /// What the review of the hub has found. A harmful skill is refused, and so is
  /// one about which the hub has not decided. One that it calls suspicious is
  /// often no attack, so the user decides: this is then a finding, as of our own
  /// check.
  Future<List<SkillFinding>> _verdictOf(
    String base,
    Map<String, String> query,
  ) async {
    final JsonMap verdict;
    try {
      verdict = await _http.askHub('$base/verify', query);
    } on RuntimeRefusal catch (refusal) {
      // Skills without a review have no such page.
      if (refusal.reason == RefusalReason.notFound) return const [];
      rethrow;
    }
    final isFailed = verdict.str('decision') == 'fail';
    if (!isFailed && (verdict.boolean('ok') ?? true)) return const [];
    final security = verdict.object('security');
    final reasons = verdict.strings('reasons').map(oneLine);
    // Any other reason, such as a block by a moderator, weighs more.
    if (isFailed &&
        security?.text('status') == _suspicious &&
        reasons.every(
          const {'security.status_not_clean', 'card.missing'}.contains,
        )) {
      return [SkillFinding.ofHub(security?.text('summary'))];
    }
    throw downloadFailed(
      'The hub classifies this skill as unsafe'
      '${reasons.isEmpty ? '' : ' (${reasons.join(', ')})'}.',
    );
  }

  /// Gets the list of harmful repositories when that of today is not there. This
  /// is only done on the way to one of them, so that its server sees an address
  /// when somebody wants a skill and not otherwise. Without an answer the list
  /// stays as it is.
  Future<void> _renewRevoked() async {
    final now = _kernel.now;
    final tried = _revokedTriedAt;
    final known = RevokedSkills(_kernel.home);
    if (known.isFresh(now) ||
        tried != null &&
            now.difference(tried).abs() < const Duration(hours: 1)) {
      return;
    }
    _revokedTriedAt = now;
    try {
      final answer = await _http
          .get(RevokedSkills.source, accept: 'application/json')
          .timeout(const Duration(seconds: 10));
      if (answer.status != 200) return;
      final list = tryDecodeJsonObject(
        utf8.decode(answer.bytes, allowMalformed: true),
      );
      if (list == null || !known.save(list, now: now)) return;
    } on RuntimeRefusal {
      return;
    } on TimeoutException {
      return;
    } on FileSystemException {
      return;
    }
    // It can be about skills that are installed.
    for (final agent in _kernel.agents.all) {
      _kernel.changed(Catalog.skills, agentId: agent.id);
    }
  }

  /// With a [name] the folder that is called so, wherever it is.
  Future<SkillDownload> _fromGitHub(GitHubSkill asked, {String? name}) async {
    final repository = '${asked.owner}/${asked.repo}';
    await _renewRevoked();
    if (RevokedSkills(_kernel.home).contains(repository)) {
      throw const SkillRevoked();
    }
    final zip = await _http.download(
      Uri.https(
        'codeload.github.com',
        '/$repository/zip/${asked.ref ?? 'HEAD'}',
      ),
    );
    final package = SkillPackage.fromZip(
      zip,
      path: asked.path.join('/'),
      name: name,
    );
    final skill = name == null
        ? asked
        : GitHubSkill(
            owner: asked.owner,
            repo: asked.repo,
            path: [
              for (final part in package.path.split('/'))
                if (part.isNotEmpty) part,
            ],
          );
    final commit = _commitOf(zip) ?? skill.ref ?? '';
    return SkillDownload(
      package: package,
      reference: '$skill',
      sourceUrl: Uri.https(
        'github.com',
        [
          skill.owner,
          skill.repo,
          if (commit.isNotEmpty) ...['tree', commit, ...skill.path],
        ].join('/'),
      ).toString(),
      revision: commit,
      fallbackName:
          skill.path.lastOrNull ??
          (package.path.isEmpty ? skill.repo : package.path.split('/').last),
      repository: repository,
    );
  }

  /// GitHub writes the commit into the comment of the archive.
  static String? _commitOf(Uint8List zip) {
    final directory = ZipDirectory()..read(InputMemoryStream(zip));
    final comment = directory.zipFileComment.trim();
    return RegExp(r'^[0-9a-f]{40}$').hasMatch(comment) ? comment : null;
  }
}
