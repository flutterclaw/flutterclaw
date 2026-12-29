import 'package:fc_client/fc_client.dart' show MachineKind;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/agent_look.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/services/app_services.dart';
import '../../app/services/notices.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import '../this_phone/parts/phone_state.dart';
import 'attention_section.dart';
import 'usage_summary.dart';
import 'voice_preferences.dart';

/// The list of settings.
class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  /// Read once per visit: what was consumed and what takes space change too
  /// slowly to be followed.
  late final Future<double> _cost;
  late final Future<int> _space;

  @override
  void initState() {
    super.initState();
    final storage = ref.read(thisPhoneProvider).storage;
    final now = ref.read(nowProvider)();
    _cost = storage
        .usage(since: UsageSummary.firstDay(now, UsageSummary.usualDays))
        .then(UsageSummary.costOf);
    _space = storage.facts().then((facts) => facts.total);
    // A figure that cannot be read is simply not shown.
    _cost.ignore();
    _space.ignore();
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return FcPage(
      title: words.settingsTitle,
      largeTitle: true,
      grouped: true,
      items: [
        // It knows the settings by other names too.
        FcBarItem(
          id: 'search',
          label: words.appSearch,
          icon: FcIcon.search,
          onPressed: () => context.cover(const SearchCover()),
        ),
      ],
      slivers: [
        const SliverToBoxAdapter(child: AttentionSection()),
        const SliverToBoxAdapter(child: _PhoneCard()),
        SliverToBoxAdapter(child: _models(context)),
        SliverToBoxAdapter(child: _app(context)),
        SliverToBoxAdapter(child: _data(context)),
        SliverToBoxAdapter(child: _more(context)),
        SliverToBoxAdapter(child: _others(context)),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
    );
  }

  Widget _models(BuildContext context) {
    final words = context.words;
    final accounts = ref.watch(thisPhoneProvider).accounts.all.watch(context);
    final connected = [
      for (final account in accounts)
        if (account.isConfigured) account,
    ];
    final book = ref.watch(lendingProvider).book;
    final lentTo = ref
        .watch(fleetProvider)
        .machines
        .watch(context)
        .where((machine) => machine.kind != MachineKind.phone)
        .where((machine) => book.isLent(machine.id))
        .length;
    return FcSection(
      children: [
        _SettingsRow(
          spot: const AccountsSpot(),
          icon: FcIcon.key,
          title: words.settingsAccounts,
          value: connected.length == 1
              ? connected.single.name
              : words.settingsAccountsCount(connected.length),
        ),
        _SettingsRow(
          spot: const LendingSpot(),
          icon: FcIcon.approval,
          title: words.settingsLending,
          value: lentTo == 0 ? null : words.settingsLendingCount(lentTo),
        ),
        FutureBuilder(
          future: _cost,
          builder: (context, cost) => _SettingsRow(
            spot: const UsageSpot(),
            icon: FcIcon.usage,
            title: words.settingsUsage,
            value: switch (cost.data) {
              final amount? when amount > 0 => words.settingsUsageLately(
                words.dollars(amount),
                UsageSummary.usualDays,
              ),
              _ => null,
            },
          ),
        ),
      ],
    );
  }

  /// Being a client of others is the smaller part of this app.
  Widget _others(BuildContext context) {
    final words = context.words;
    final machines = ref.watch(fleetProvider).machines.watch(context);
    return FcSection(
      header: words.settingsOtherMachines,
      children: [
        _SettingsRow(
          spot: const MachinesSpot(),
          icon: FcIcon.computer,
          title: words.settingsMachines,
          value: machines.length > 1
              ? words.settingsMachinesCount(machines.length)
              : words.appThisPhone,
        ),
      ],
    );
  }

  Widget _app(BuildContext context) {
    final words = context.words;
    final preferences = ref.watch(preferencesProvider);
    final permission = ref.watch(noticesProvider).permission.watch(context);
    final voice = VoicePreferences(preferences).voiceName.watch(context);
    return FcSection(
      children: [
        _SettingsRow(
          spot: const NotificationsSpot(),
          icon: FcIcon.notifications,
          role: FcTileRole.third,
          title: words.settingsNotifications,
          value: permission == NoticePermission.granted
              ? words.settingsOn
              : words.settingsOff,
        ),
        _SettingsRow(
          spot: const VoiceSpot(),
          icon: FcIcon.mic,
          role: FcTileRole.third,
          title: words.settingsVoice,
          value: voice ?? words.settingsVoiceSystem,
        ),
        _SettingsRow(
          spot: const AppearanceSpot(),
          icon: FcIcon.appearance,
          role: FcTileRole.third,
          title: words.settingsAppearance,
          value: switch (preferences.appearance.watch(context)) {
            FcAppearance.system => words.settingsSystemDefault,
            FcAppearance.light => words.settingsLookLight,
            FcAppearance.dark => words.settingsLookDark,
          },
        ),
      ],
    );
  }

  Widget _data(BuildContext context) {
    final words = context.words;
    return FcSection(
      children: [
        _SettingsRow(
          spot: const PrivacySpot(),
          icon: FcIcon.privacy,
          role: FcTileRole.second,
          title: words.settingsPrivacy,
        ),
        FutureBuilder(
          future: _space,
          builder: (context, space) => _SettingsRow(
            spot: const StorageSpot(),
            icon: FcIcon.storage,
            role: FcTileRole.second,
            title: words.settingsStorage,
            value: switch (space.data) {
              final bytes? => words.bytes(bytes),
              null => null,
            },
          ),
        ),
      ],
    );
  }

  Widget _more(BuildContext context) {
    final words = context.words;
    return FcSection(
      children: [
        _SettingsRow(
          spot: const HelpSpot(),
          icon: FcIcon.help,
          role: FcTileRole.plain,
          title: words.settingsHelp,
        ),
        _SettingsRow(
          spot: const AdvancedSpot(),
          icon: FcIcon.advanced,
          role: FcTileRole.plain,
          title: words.settingsAdvanced,
        ),
        _SettingsRow(
          spot: const AboutSpot(),
          icon: FcIcon.info,
          role: FcTileRole.plain,
          title: words.settingsAbout,
          value: ref.watch(factsProvider).version,
        ),
      ],
    );
  }
}

/// This phone, on top like the owner of an account: the agent that answers first,
/// and how the agents here are.
class _PhoneCard extends ConsumerWidget {
  const _PhoneCard();

  static const double _face = 52;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final state = PhoneLook.watch(context, ref);
    final agents = ref
        .watch(fleetProvider)
        .machines
        .watch(context)
        .where((machine) => machine.kind == MachineKind.phone)
        .expand((machine) => machine.agents.all.watch(context))
        .toList();
    final first =
        agents.where((agent) => agent.isDefault).firstOrNull ??
        agents.firstOrNull;
    return FcSection(
      children: [
        FcRow(
          leading: first == null ? null : OrbOf(first, size: _face),
          icon: first == null ? FcIcon.phone : null,
          title: words.settingsThisPhone,
          subtitle: [
            state.label,
            if (state.tone == FcTone.success)
              words.machinesAgents(agents.length),
          ].join(' · '),
          subtitleTone: state.tone,
          selected: _wayTo(context.shownBeside) == const ThisPhoneSpot(),
          onTap: () => context.open(const ThisPhoneSpot()),
        ),
      ],
    );
  }
}

/// Where the list leads to [spot]. The inbox and the search open pages that are
/// further down.
Spot? _wayTo(Spot? spot) => switch (spot) {
  AccountSpot() => const AccountsSpot(),
  MachineSpot() => const MachinesSpot(),
  ConnectionsSpot() ||
  ConnectionSpot() ||
  HelperSpot() ||
  ChannelsSpot() ||
  ChannelSpot() ||
  ChannelGroupSpot() ||
  ServicesSpot() ||
  ServiceSpot() ||
  WebSearchSpot() ||
  EmailSpot() ||
  EmailAccountSpot() ||
  LinuxSpot() => const ThisPhoneSpot(),
  LendingToSpot() ||
  LendingHistorySpot() ||
  OtherAppsSpot() => const LendingSpot(),
  LogSpot() => const HelpSpot(),
  _ => spot,
};

/// One entry of the list, marked while its page stands beside it.
class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    required this.spot,
    required this.icon,
    required this.title,
    this.role = FcTileRole.accent,
    this.value,
  });

  final Spot spot;
  final FcIcon icon;

  /// One for each group.
  final FcTileRole role;
  final String title;
  final String? value;

  @override
  Widget build(BuildContext context) => FcRow(
    icon: icon,
    iconTile: !context.fc.isApple,
    tileRole: role,
    title: title,
    value: value,
    selected: _wayTo(context.shownBeside) == spot,
    onTap: () => context.open(spot),
  );
}
