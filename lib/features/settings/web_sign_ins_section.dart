import 'package:fc_client/fc_client.dart' show Trouble, TroubleKind;
import 'package:fc_design/fc_design.dart';
import 'package:fc_phone/fc_phone.dart' show PhoneFailed, WebViews;
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/services/app_services.dart';
import '../../words/words.dart';

/// Ends what the browser of the agents is signed in to. An agent does that too when
/// it is asked, but for one site at a time.
class WebSignInsSection extends ConsumerStatefulWidget {
  const WebSignInsSection({super.key});

  @override
  ConsumerState<WebSignInsSection> createState() => _WebSignInsSectionState();
}

class _WebSignInsSectionState extends ConsumerState<WebSignInsSection>
    with Acting {
  Future<void> _signOut(WebViews views) async {
    final words = context.words;
    final isSure = await showFcConfirm(
      context,
      title: words.settingsPrivacySitesTitle,
      message: words.settingsPrivacySitesNote,
      confirm: words.settingsPrivacySites,
      destructive: true,
    );
    if (!isSure || !mounted) return;
    await act(() async {
      try {
        await views.forget();
      } on PhoneFailed catch (error) {
        throw Trouble(TroubleKind.broken, detail: error.message);
      }
    }, done: words.settingsPrivacySitesDone);
  }

  @override
  Widget build(BuildContext context) {
    final views = ref.watch(phoneProvider).webViews;
    if (views == null) return const SizedBox.shrink();
    final words = context.words;
    return FcSection(
      footer: words.settingsPrivacySitesNote,
      children: [
        FcButtonRow(
          label: words.settingsPrivacySites,
          icon: FcIcon.web,
          destructive: true,
          busy: isBusy(),
          onPressed: () => _signOut(views),
        ),
      ],
    );
  }
}
