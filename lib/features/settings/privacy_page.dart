import 'dart:async';

import 'package:fc_client/fc_client.dart' show MachineKind;
import 'package:fc_design/fc_design.dart';
import 'package:fc_llm/fc_llm.dart'
    show downloadedProviderId, isOnPhone, phoneProviderId;
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/owner.dart';
import '../../app/services/app_services.dart';
import '../../app/services/own_recognition.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import 'links.dart';
import 'lock_section.dart';
import 'web_pictures_section.dart';
import 'web_sign_ins_section.dart';

/// What leaves the phone, and what is protected.
class PrivacyPage extends ConsumerStatefulWidget {
  const PrivacyPage({super.key});

  @override
  ConsumerState<PrivacyPage> createState() => _PrivacyPageState();
}

class _PrivacyPageState extends ConsumerState<PrivacyPage> with Acting {
  /// Two questions, because nothing of it can be brought back.
  Future<void> _erase() async {
    final words = context.words;
    final first = await showFcConfirm(
      context,
      title: words.settingsPrivacyEraseTitle,
      message: words.settingsPrivacyEraseText,
      confirm: words.settingsPrivacyEraseContinue,
      destructive: true,
    );
    if (!first || !mounted) return;
    final second = await showFcConfirm(
      context,
      title: words.settingsPrivacyEraseAgainTitle,
      message: words.settingsPrivacyEraseAgainText,
      confirm: words.settingsPrivacyErase,
      destructive: true,
    );
    if (!second || !mounted) return;
    if (!await isOwner(context, ref, reason: words.appOwnerErase)) return;
    if (!mounted) return;
    final navigator = AppNavigator.of(context);
    final preferences = ref.read(preferencesProvider);
    final storage = ref.read(thisPhoneProvider).storage;
    final fleet = ref.read(fleetProvider);
    final erased = await act(() async {
      // First, because these can still be reached when something goes wrong.
      for (final machine in [...fleet.machines.value]) {
        if (machine.kind != MachineKind.phone) await fleet.remove(machine.id);
      }
      await storage.eraseEverything();
    });
    if (!erased) return;
    // Nothing is left, so the app begins as it did the first time.
    preferences.reset();
    navigator
      ..go(Destination.chats)
      ..cover(const WelcomeCover());
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final preferences = ref.watch(preferencesProvider);
    final hearsItself =
        ref.watch(ownRecognitionProvider).state.watch(context)
            is OwnRecognitionReady;
    final connected = [
      for (final account
          in ref.watch(thisPhoneProvider).accounts.all.watch(context))
        if (account.isConfigured) account,
    ];
    final builtIn = connected
        .where((account) => account.id == phoneProviderId)
        .firstOrNull;
    final companies = [
      for (final account in connected)
        if (!isOnPhone(account.id)) account.name,
    ];
    final hasDownloaded = connected.any(
      (account) => account.id == downloadedProviderId,
    );
    final isAllHere = connected.isNotEmpty && companies.isEmpty;
    return FcPage(
      title: words.settingsPrivacy,
      grouped: true,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              FcWidth.of(context).margin,
              FcSpace.x4,
              FcWidth.of(context).margin,
              FcSpace.x1,
            ),
            child: Semantics(
              header: true,
              child: WholeWords(
                isAllHere
                    ? words.settingsPrivacyHeadlineAllHere
                    : words.settingsPrivacyHeadline,
                style: context.type.title,
              ),
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: FcSection(
            header: words.settingsPrivacyWhere,
            footer: words.settingsPrivacyNoTracking,
            children: [
              FcRow(
                icon: FcIcon.phone,
                title: words.settingsPrivacyPhone,
                subtitle: words.settingsPrivacyPhoneText,
              ),
              if (builtIn != null)
                FcRow(
                  icon: FcIcon.model,
                  title: words.settingsPrivacyBuiltIn,
                  subtitle: words.settingsPrivacyBuiltInText(builtIn.name),
                  onTap: () => context.open(const AccountsSpot()),
                ),
              if (hasDownloaded)
                FcRow(
                  icon: FcIcon.download,
                  title: words.settingsPrivacyOpenModels,
                  subtitle: words.settingsPrivacyOpenModelsText,
                  onTap: () => context.open(const AccountsSpot()),
                ),
              if (!isAllHere)
                FcRow(
                  icon: FcIcon.cloud,
                  title: words.settingsPrivacyCompany,
                  subtitle: companies.isEmpty
                      ? words.settingsPrivacyCompanyUnnamed
                      : words.settingsPrivacyCompanyNamed(
                          words.list(companies),
                        ),
                  onTap: () => context.open(const AccountsSpot()),
                ),
              FcRow(
                icon: FcIcon.mic,
                title: words.settingsPrivacySpeech,
                subtitle: hearsItself
                    ? words.settingsPrivacySpeechOwn
                    : context.fc.isApple
                    ? words.settingsPrivacySpeechApple
                    : words.settingsPrivacySpeechAndroid,
              ),
              FcRow(
                icon: FcIcon.computer,
                title: words.settingsPrivacyMachines,
                subtitle: words.settingsPrivacyMachinesText,
                onTap: () => context.open(const LendingSpot()),
              ),
              FcRow(
                icon: FcIcon.link,
                title: words.settingsPrivacyPolicy,
                onTap: () => unawaited(
                  browse(context, ref.read(outsideProvider), Links.privacy),
                ),
              ),
            ],
          ),
        ),
        const SliverToBoxAdapter(child: LockSection()),
        SliverToBoxAdapter(
          child: FcSection(
            footer: words.settingsPrivacyHideNote,
            children: [
              FcSwitchRow(
                icon: FcIcon.hide,
                title: context.fc.isApple
                    ? words.settingsPrivacyHideApple
                    : words.settingsPrivacyHideAndroid,
                value: preferences.privateScreen.watch(context),
                onChanged: (value) => preferences.privateScreen.value = value,
              ),
            ],
          ),
        ),
        const SliverToBoxAdapter(child: WebPicturesSection()),
        const SliverToBoxAdapter(child: WebSignInsSection()),
        SliverToBoxAdapter(
          child: FcSection(
            footer: words.settingsPrivacyEraseNote,
            children: [
              FcButtonRow(
                label: words.settingsPrivacyErase,
                icon: FcIcon.delete,
                destructive: true,
                busy: isBusy(),
                onPressed: _erase,
              ),
            ],
          ),
        ),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
    );
  }
}
