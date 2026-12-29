import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart'
    show AssetBundle, AssetManifest, rootBundle;
import 'package:flutter/widgets.dart';

import '../../app/parts/loaded.dart';
import '../../words/words.dart';

/// A package and the licenses it comes with.
typedef PackageLicenses = ({String name, List<LicenseEntry> entries});

/// Of what brings Linux to Android and to iOS. An app has only those of the
/// programs that are in it.
const _linux = [
  'assets/licenses/sandbox.txt',
  'assets/licenses/iphone-linux.txt',
];

/// All licenses of what the app is built from, by package.
Future<List<PackageLicenses>> readLicenses([AssetBundle? bundle]) async {
  final byPackage = <String, List<LicenseEntry>>{};
  void add(LicenseEntry entry) {
    for (final package in entry.packages) {
      (byPackage[package] ??= []).add(entry);
    }
  }

  await for (final entry in LicenseRegistry.licenses) {
    add(entry);
  }
  (await _linuxLicenses(bundle ?? rootBundle)).forEach(add);
  final names = byPackage.keys.toList()
    ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  return [for (final name in names) (name: name, entries: byPackage[name]!)];
}

Future<List<LicenseEntry>> _linuxLicenses(AssetBundle bundle) async {
  final manifest = await AssetManifest.loadFromAssetBundle(bundle);
  final assets = manifest.listAssets();
  return [
    for (final file in _linux)
      if (assets.contains(file))
        for (final part in (await bundle.loadString(
          file,
          cache: false,
        )).split('\n${'-' * 80}\n'))
          if (part.split('\n\n') case [final name, ...final paragraphs])
            LicenseEntryWithLineBreaks([name], paragraphs.join('\n\n')),
  ];
}

Future<void> showLicensesSheet(BuildContext context) => showFcSheet<void>(
  context,
  title: context.words.settingsAboutLicenses,
  initial: 0.85,
  builder: (context) => Loaded<List<PackageLicenses>>(
    load: readLicenses,
    waiting: const FcSkeleton.rows(8, leading: false),
    builder: (context, packages, _) => CustomScrollView(
      slivers: [
        FcSliverSection(
          itemCount: packages.length,
          itemBuilder: (context, index) => FcRow(
            title: packages[index].name,
            onTap: () => unawaited(_showText(context, packages[index])),
          ),
        ),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
    ),
  ),
);

Future<void> _showText(BuildContext context, PackageLicenses package) {
  final paragraphs = [for (final entry in package.entries) ...entry.paragraphs];
  return showFcSheet<void>(
    context,
    title: package.name,
    initial: 0.85,
    builder: (context) => ListView.builder(
      padding: EdgeInsets.fromLTRB(
        FcWidth.of(context).margin,
        FcSpace.x2,
        FcWidth.of(context).margin,
        FcSpace.x6 + MediaQuery.paddingOf(context).bottom,
      ),
      itemCount: paragraphs.length,
      itemBuilder: (context, index) {
        final paragraph = paragraphs[index];
        final isCentered = paragraph.indent == LicenseParagraph.centeredIndent;
        return Padding(
          padding: EdgeInsetsDirectional.only(
            start: isCentered ? 0 : FcSpace.x4 * paragraph.indent,
            bottom: FcSpace.x3,
          ),
          child: Text(
            paragraph.text,
            textAlign: isCentered ? TextAlign.center : TextAlign.start,
            textDirection: TextDirection.ltr,
            style: context.type.footnote,
          ),
        );
      },
    ),
  );
}
