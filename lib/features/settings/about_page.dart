import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/services/app_services.dart';
import '../../words/words.dart';
import 'licenses_sheet.dart';
import 'links.dart';

/// Version, licenses, links.
class AboutPage extends ConsumerWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final facts = ref.watch(factsProvider);
    final outside = ref.watch(outsideProvider);
    FcRow link(String title, Uri page) => FcRow(
      icon: FcIcon.link,
      title: title,
      onTap: () => unawaited(browse(context, outside, page)),
    );
    return FcPage(
      title: words.settingsAbout,
      grouped: true,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(
              vertical: FcSpace.x8,
              horizontal: FcSpace.x6,
            ),
            child: Column(
              children: [
                const ExcludeSemantics(
                  child: AgentOrb(
                    hue: AgentHue.wing,
                    size: FcSpace.x12 * 2,
                    emoji: '🦞',
                  ),
                ),
                const SizedBox(height: FcSpace.x4),
                Semantics(
                  header: true,
                  // A name is never broken in two.
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text('FlutterClaw', style: context.type.largeTitle),
                  ),
                ),
                const SizedBox(height: FcSpace.x1),
                Text(
                  words.settingsAboutVersion(facts.version, facts.build),
                  style: context.type.footnote.copyWith(
                    color: context.colors.textSecondary,
                  ),
                ),
                const SizedBox(height: FcSpace.x3),
                Text(
                  words.settingsAboutLine,
                  style: context.type.callout,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: FcSection(
            children: [
              link(words.settingsAboutSource, Links.source),
              FcRow(
                icon: FcIcon.document,
                title: words.settingsAboutLicenses,
                onTap: () => unawaited(showLicensesSheet(context)),
              ),
            ],
          ),
        ),
        SliverToBoxAdapter(
          child: FcSection(
            header: words.settingsAboutThanks,
            footer: words.settingsAboutThanksNote,
            children: [
              link(words.settingsAboutHermes, Links.hermes),
              link(words.settingsAboutOpenClaw, Links.openClaw),
            ],
          ),
        ),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
    );
  }
}
