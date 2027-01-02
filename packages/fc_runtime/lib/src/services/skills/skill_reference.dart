import 'package:meta/meta.dart';

import '../../kernel/refuse.dart';

/// Where to get a skill.
@immutable
sealed class SkillReference {
  const SkillReference();

  /// Reads what people paste:
  ///
  /// - `@owner/slug`, `owner/slug`, `slug` and pages of [hub]: the skill hub
  /// - `skills-sh:owner/repo/slug` and pages of skills.sh: that directory, of
  ///   which the hub knows where the skills are
  /// - `https://github.com/owner/repo[/tree/ref/path]`,
  ///   `github:owner/repo[/path]` and `owner/repo/path`: a GitHub repository
  static SkillReference parse(String reference, {required Uri hub}) {
    final pasted = reference.trim();
    // Browsers leave the beginning out of what they show.
    final text =
        [hub.host, 'skills.sh', 'github.com'].any(
          (host) =>
              pasted.startsWith('$host/') || pasted.startsWith('www.$host/'),
        )
        ? 'https://$pasted'
        : pasted;
    final url = Uri.tryParse(text);
    if (url != null && (url.isScheme('https') || url.isScheme('http'))) {
      final segments = [
        for (final segment in url.pathSegments)
          if (segment.isNotEmpty) segment,
      ];
      final host = url.host.replaceFirst(RegExp(r'^www\.'), '');
      if (host == 'github.com' && segments.length >= 2) {
        final isTree =
            segments.length >= 4 &&
            (segments[2] == 'tree' || segments[2] == 'blob');
        final path = isTree ? segments.sublist(4) : const <String>[];
        return _gitHub(
          segments[0],
          segments[1].replaceFirst(RegExp(r'\.git$'), ''),
          ref: isTree ? segments[3] : null,
          path: path.isNotEmpty && path.last.toLowerCase() == 'skill.md'
              ? path.sublist(0, path.length - 1)
              : path,
        );
      }
      switch ((host, segments)) {
        case ('skills.sh', [final owner, final repo, final slug]):
          return _skillsSh(owner, repo, slug);
        case (final site, ['skills-sh', final owner, final repo, final slug])
            when site == hub.host:
          return _skillsSh(owner, repo, slug);
        default:
      }
      if (host == hub.host) {
        final parts = [
          for (final segment in segments)
            if (segment != 'skills') segment,
        ];
        if (parts.length == 2) return _hub(parts[0], parts[1]);
        if (parts.length == 1) return _hub(null, parts[0]);
      }
      throw invalid(
        'reference',
        'Only pages of ${hub.host}, skills.sh and GitHub can be installed '
            'from.',
      );
    }

    if (text.startsWith(SkillsShSkill.prefix)) {
      return switch (text.substring(SkillsShSkill.prefix.length).split('/')) {
        [final owner, final repo, final slug] => _skillsSh(owner, repo, slug),
        _ => throw _malformed,
      };
    }
    final parts = text
        .replaceFirst(RegExp('^(?:github|clawhub):'), '')
        .split('/');
    if (text.startsWith('github:') || parts.length > 2) {
      if (parts.length < 2) throw _malformed;
      return _gitHub(parts[0], parts[1], path: parts.sublist(2));
    }
    return parts.length == 2
        ? _hub(parts[0], parts[1])
        : _hub(null, parts.single);
  }

  static HubSkill _hub(String? owner, String slug) {
    final name = owner?.replaceFirst('@', '');
    if (!_part.hasMatch(slug) || name != null && !_part.hasMatch(name)) {
      throw _malformed;
    }
    return HubSkill(owner: name, slug: slug);
  }

  static SkillsShSkill _skillsSh(String owner, String repo, String slug) {
    if (![owner, repo, slug].every(_part.hasMatch)) throw _malformed;
    return SkillsShSkill(owner: owner, repo: repo, slug: slug);
  }

  static GitHubSkill _gitHub(
    String owner,
    String repo, {
    String? ref,
    List<String> path = const [],
  }) {
    final clean = [
      for (final part in path)
        if (part.isNotEmpty) part,
    ];
    if (!_part.hasMatch(owner) ||
        !_part.hasMatch(repo) ||
        ref != null && !_ref.hasMatch(ref) ||
        clean.any((part) => part == '.' || part == '..')) {
      throw _malformed;
    }
    return GitHubSkill(owner: owner, repo: repo, ref: ref, path: clean);
  }

  static final RegExp _part = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$');
  static final RegExp _ref = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._/-]{0,199}$');

  static final _malformed = invalid(
    'reference',
    'Use @owner/skill for the hub, or the address of a directory on GitHub.',
  );
}

final class HubSkill extends SkillReference {
  const HubSkill({required this.slug, this.owner});

  /// Null when only the name was given and the hub decides.
  final String? owner;
  final String slug;

  @override
  String toString() => owner == null ? slug : '@$owner/$slug';
}

/// A skill of the directory skills.sh, which the hub lists beside its own.
final class SkillsShSkill extends SkillReference {
  const SkillsShSkill({
    required this.owner,
    required this.repo,
    required this.slug,
  });

  static const String prefix = 'skills-sh:';

  /// Of the repository at GitHub.
  final String owner;
  final String repo;
  final String slug;

  @override
  String toString() => '$prefix$owner/$repo/$slug';
}

final class GitHubSkill extends SkillReference {
  const GitHubSkill({
    required this.owner,
    required this.repo,
    this.ref,
    this.path = const [],
  });

  final String owner;
  final String repo;

  /// Branch, tag or commit; null for the default branch.
  final String? ref;
  final List<String> path;

  @override
  String toString() => 'github:${[owner, repo, ...path].join('/')}';
}
