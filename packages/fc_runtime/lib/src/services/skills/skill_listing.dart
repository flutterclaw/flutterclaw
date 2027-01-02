import 'package:fc_core/fc_core.dart';

import '../../api/catalog.dart';
import '../../api/refusal.dart';
import '../shared/text.dart';
import 'skill_reference.dart';

/// What the hub tells in [item] about one skill. Null for what this app cannot install, so that it is not offered.
SkillListing? skillListing(JsonMap item, {required Uri hub}) {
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
      install?.text('reference') ?? (handle == null ? slug : '@$handle/$slug'),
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
