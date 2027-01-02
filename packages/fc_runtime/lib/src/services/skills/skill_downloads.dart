import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:fc_core/fc_core.dart';
import 'package:http/http.dart' as http;
import 'package:meta/meta.dart';

import '../../api/catalog.dart';
import '../../api/event.dart';
import '../../api/host.dart';
import '../../api/refusal.dart';
import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';
import '../../tools/net/address_guard.dart';
import '../shared/text.dart';
import 'revoked_skills.dart';
import 'skill_hub_account.dart';
import 'skill_package.dart';
import 'skill_reference.dart';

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
  });

  final SkillPackage package;
  final String reference;
  final String sourceUrl;

  /// Version of the hub, or commit.
  final String revision;
  final String fallbackName;

  /// The repository at GitHub that has the files, as `owner/repo`.
  final String? repository;
}

/// Finds and downloads skills from ClawHub and GitHub.
final class SkillDownloads {
  SkillDownloads(this._kernel)
    : account = SkillHubAccount(_kernel.host.secrets);

  static const int _maxArchiveBytes = 25 * 1024 * 1024;
  static const int _maxAnswerBytes = 1024 * 1024;
  static const Duration _patience = Duration(seconds: 30);

  final Kernel _kernel;
  final SkillHubAccount account;
  DateTime? _revokedTriedAt;

  Uri get _hub =>
      Uri.parse(_kernel.setting('skills.hub_url', 'https://clawhub.ai'));

  /// What the hub has for [query]; what is popular when it is empty.
  Future<List<SkillListing>> search(String query, {required int limit}) async {
    final text = query.trim();
    final json = await _askHub(
      text.isEmpty ? '/api/v1/trending' : '/api/v1/search',
      {
        if (text.isEmpty) 'kind': 'skills' else 'q': text,
        'limit': '${limit.clamp(1, 50)}',
      },
    );
    return [
      for (final item in [...json.objects('results'), ...json.objects('items')])
        ?_listing(item),
    ].take(limit).toList();
  }

  /// Asks the hub whether it knows [token], and keeps it if so.
  Future<bool> signIn(String token) async {
    final answer = await _get(
      Uri.parse('${SkillHubAccount.origin}/api/v1/whoami'),
      maxBytes: _maxAnswerBytes,
      accept: 'application/json',
      token: token,
    );
    if (const {401, 403}.contains(answer.status)) return false;
    if (answer.status != 200) {
      throw _statusProblem(answer.status, _hub.host);
    }
    await account.save(token);
    return true;
  }

  static SkillListing? _listing(JsonMap item) {
    final slug = item.text('slug');
    if (slug == null) return null;
    final owner =
        item.text('ownerHandle') ??
        item.object('publisher')?.text('handle') ??
        item.object('owner')?.text('handle');
    return SkillListing(
      reference:
          item.object('install')?.text('reference') ??
          (owner == null ? slug : '@$owner/$slug'),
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
        GitHubSkill() => await _fromGitHub(parsed),
      };
    } finally {
      await lease.release();
    }
  }

  Future<SkillDownload> _fromHub(HubSkill skill) async {
    final base = '/api/v1/skills/${skill.slug}';
    final query = {'ownerHandle': ?skill.owner};
    final install = await _askHub('$base/install', query);
    if (!(install.boolean('ok') ?? true)) {
      throw _failed(
        oneLine(install.text('message') ?? 'The hub refuses this skill.'),
      );
    }
    await _checkVerdict(base, query);

    final sourceUrl = _hub
        .replace(pathSegments: [?skill.owner, skill.slug])
        .toString();
    if (install.object('github') case final github?) {
      final [owner, repo] = switch (github.str('repo')?.split('/')) {
        [final owner, final repo] => [owner, repo],
        _ => throw _failed('The hub sent an answer that makes no sense.'),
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
        reference: '$skill',
        sourceUrl: sourceUrl,
        revision: source.revision,
        fallbackName: skill.slug,
        repository: source.repository,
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
      package: SkillPackage.fromZip(await _download(url)),
      reference: '$skill',
      sourceUrl: sourceUrl,
      revision: version,
      fallbackName: skill.slug,
    );
  }

  /// Asks the hub whether its own review found the skill to be harmful.
  Future<void> _checkVerdict(String base, Map<String, String> query) async {
    final JsonMap verdict;
    try {
      verdict = await _askHub('$base/verify', query);
    } on RuntimeRefusal catch (refusal) {
      // Skills without a review have no such page.
      if (refusal.reason == RefusalReason.notFound) return;
      rethrow;
    }
    if (verdict.str('decision') != 'fail') return;
    final reasons = verdict.strings('reasons').map(oneLine).join(', ');
    throw _failed(
      'The hub classifies this skill as unsafe'
      '${reasons.isEmpty ? '' : ' ($reasons)'}.',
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
      final answer = await _get(
        RevokedSkills.source,
        maxBytes: _maxAnswerBytes,
        accept: 'application/json',
      ).timeout(const Duration(seconds: 10));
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

  Future<SkillDownload> _fromGitHub(GitHubSkill skill) async {
    final repository = '${skill.owner}/${skill.repo}';
    await _renewRevoked();
    if (RevokedSkills(_kernel.home).contains(repository)) {
      throw const SkillRevoked();
    }
    final zip = await _download(
      Uri.https(
        'codeload.github.com',
        '/${skill.owner}/${skill.repo}/zip/${skill.ref ?? 'HEAD'}',
      ),
    );
    final path = skill.path.join('/');
    final package = SkillPackage.fromZip(zip, path: path);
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
          (package.directoryName.isEmpty ? skill.repo : package.directoryName),
      repository: repository,
    );
  }

  /// GitHub writes the commit into the comment of the archive.
  static String? _commitOf(Uint8List zip) {
    final directory = ZipDirectory()..read(InputMemoryStream(zip));
    final comment = directory.zipFileComment.trim();
    return RegExp(r'^[0-9a-f]{40}$').hasMatch(comment) ? comment : null;
  }

  Future<JsonMap> _askHub(String path, Map<String, String> query) async {
    final answer = await _get(
      _hub.replace(path: path, queryParameters: query.isEmpty ? null : query),
      maxBytes: _maxAnswerBytes,
      accept: 'application/json',
    );
    final json = tryDecodeJsonObject(
      utf8.decode(answer.bytes, allowMalformed: true),
    );
    // A refusal of the hub is an answer with a reason, whatever its status.
    if (json != null && (answer.status < 400 || json['ok'] == false)) {
      return json;
    }
    throw _statusProblem(answer.status, _hub.host);
  }

  Future<Uint8List> _download(Uri url) async {
    final answer = await _get(
      url,
      maxBytes: _maxArchiveBytes,
      accept: 'application/zip, application/octet-stream',
    );
    if (answer.status == 200) return answer.bytes;
    throw _statusProblem(answer.status, url.host);
  }

  static RuntimeRefusal _statusProblem(int status, String host) =>
      switch (status) {
        404 || 410 => notFound('reference', 'There is no such skill at $host.'),
        429 => _failed('$host is busy. Try again in a few minutes.'),
        _ => _failed('$host answered with an error ($status).'),
      };

  /// Follows redirects by hand, because every address on the way must be a
  /// public one with a certificate, apart from the hub the user configured.
  ///
  /// With a [token] the hub gets that one, otherwise the one of the account. If it
  /// does not know the latter any more, it is asked as by anybody.
  Future<({int status, Uint8List bytes})> _get(
    Uri start, {
    required int maxBytes,
    required String accept,
    String? token,
  }) async {
    var isAnonymous = false;
    var url = start;
    for (var hop = 0; hop <= 5; hop++) {
      final isHub = url.origin == _hub.origin;
      if (!isHub && (!url.isScheme('https') || isLocalLiteral(url)) ||
          refusalOfUrl(url, isTrusted: isHub) != null) {
        throw _failed('The download leads to an address that is not allowed.');
      }
      try {
        final request = http.Request('GET', url)
          ..followRedirects = false
          ..headers['accept'] = accept
          ..headers['user-agent'] = 'FlutterClaw';
        final bearer = isAnonymous
            ? null
            : token ?? await account.tokenFor(url);
        if (bearer != null && url.origin == SkillHubAccount.origin) {
          request.headers['authorization'] = 'Bearer $bearer';
        }
        final response = await _kernel.http.send(request).timeout(_patience);
        if (response.statusCode == 401 && bearer != null && token == null) {
          await response.stream.listen(null).cancel();
          isAnonymous = true;
          continue;
        }
        final location = response.headers['location'];
        if (const {301, 302, 303, 307, 308}.contains(response.statusCode) &&
            location != null) {
          await response.stream.listen(null).cancel();
          url = url.resolve(location);
          continue;
        }
        return (
          status: response.statusCode,
          bytes: await _read(response, maxBytes),
        );
      } on TimeoutException {
        throw _failed('${url.host} does not answer.');
      } on http.ClientException {
        throw _failed('${url.host} cannot be reached.');
      } on IOException {
        throw _failed('${url.host} cannot be reached.');
      } on FormatException {
        throw _failed('${url.host} sent an answer that makes no sense.');
      }
    }
    throw _failed('${start.host} redirects too often.');
  }

  static Future<Uint8List> _read(
    http.StreamedResponse response,
    int maxBytes,
  ) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream.timeout(_patience)) {
      bytes.add(chunk);
      if (bytes.length > maxBytes) {
        throw _failed('The download is larger than ${maxBytes >> 20} MB.');
      }
    }
    return bytes.takeBytes();
  }

  static RuntimeRefusal _failed(String detail) => RuntimeRefusal(
    RefusalReason.invalidParams,
    field: 'reference',
    detail: detail,
  );
}
