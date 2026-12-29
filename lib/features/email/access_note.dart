import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'email_words.dart';

/// What has to be done at a mail service before it lets an app in, with the page
/// where that is done. Nothing for one that takes the usual password.
class AccessNote extends ConsumerWidget {
  const AccessNote(this.provider, {super.key});

  final MailProvider provider;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final page = pageOfMail(provider);
    final name = provider.name;
    final needsPassword = provider.access == MailAccess.appPassword;
    if (!needsPassword && !provider.hasToAllow) return const SizedBox.shrink();
    return FcSection(
      header: needsPassword
          ? words.emailAppPasswordTitle(name)
          : words.emailAllowTitle,
      footer: [
        if (provider.hasToAllow) words.emailAllowText(name),
        if (needsPassword) words.emailAppPasswordText(name),
      ].join(' '),
      children: [
        if (page != null)
          FcRow(
            icon: FcIcon.link,
            title: needsPassword
                ? words.emailAppPasswordOpen
                : words.emailAllowOpen(name),
            subtitle: page.host,
            onTap: () => unawaited(
              attempt(context, () => ref.read(outsideProvider).browse(page)),
            ),
          ),
      ],
    );
  }
}
