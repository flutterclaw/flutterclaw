import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/mark.dart';
import '../../app/parts/page_head.dart' show Inset;
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'account_facts.dart';
import 'companies.dart';

/// The first step: whose models. All of them, with a search.
class CompanyList extends ConsumerStatefulWidget {
  const CompanyList({required this.onChosen, this.onClose, super.key});

  /// Stands for a server that is not in the list.
  static const ownServer = 'own';

  final ValueChanged<String> onChosen;

  /// Set when this is the first page. Otherwise it lies above [FirstAccount],
  /// which has said what this is about.
  final VoidCallback? onClose;

  @override
  ConsumerState<CompanyList> createState() => _CompanyListState();
}

class _CompanyListState extends ConsumerState<CompanyList> {
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  bool _fits(ProviderView company, {ProviderView? also}) {
    final words = context.words;
    final text =
        '${company.name} ${words.companySummary(company) ?? ''} '
                '${also?.name ?? ''}'
            .toLowerCase();
    return _query.text.toLowerCase().trim().split(' ').every(text.contains);
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final accounts = ref.watch(thisPhoneProvider).accounts;
    final all = accounts.all.watch(context);
    final isInChina = accounts.isInMainlandChina.watch(context);
    final browser = <ProviderView>[];
    final key = <ProviderView>[];
    final home = <ProviderView>[];
    final onPhone = <ProviderView>[];
    final pair = planAndKeyOf(all);
    final builtIn = all
        .where((view) => companyOf(view.id).isBuiltIn)
        .firstOrNull;
    final hasDownloads = all.any((view) => companyOf(view.id).isDownloaded);
    for (final company in all) {
      // Its key is asked for on the page of the plan.
      if (company.isCustom || company.id == pair?.byKey.id) continue;
      // The page of the downloaded models offers the built-in one as well.
      if (companyOf(company.id).isBuiltIn && hasDownloads) continue;
      final also = company.id == pair?.plan.id
          ? pair?.byKey
          : companyOf(company.id).isDownloaded
          ? builtIn
          : null;
      if (!_fits(company, also: also)) continue;
      if (companyOf(company.id).isOnPhone) {
        onPhone.add(company);
      } else if (canSignIn(company)) {
        // The account that most people have already.
        browser.insert(company.id == 'chatgpt' ? 0 : browser.length, company);
      } else if (company.auth.contains(ProviderAuth.none)) {
        home.add(company);
      } else {
        key.add(company);
      }
    }
    Widget group(
      String header,
      List<ProviderView> companies, {
      bool withOwn = false,
    }) => SliverToBoxAdapter(
      child: FcSection(
        header: header,
        children: [
          for (final company in companies)
            _CompanyRow(
              company,
              builtIn: companyOf(company.id).isDownloaded ? builtIn : null,
              onTap: () => widget.onChosen(company.id),
            ),
          if (withOwn)
            FcRow(
              title: words.accountsOwnServer,
              subtitle: isInChina
                  ? words.accountsOwnServerTextInChina
                  : words.accountsOwnServerText,
              leading: const _ServerTile(),
              onTap: () => widget.onChosen(CompanyList.ownServer),
            ),
        ],
      ),
    );
    final foundNone =
        browser.isEmpty && key.isEmpty && home.isEmpty && onPhone.isEmpty;
    final close = widget.onClose;
    return FcPage(
      title: close == null ? words.accountsAllProviders : words.accountsAdd,
      // On Android none of the pages that add something has a large title. On iOS
      // it would be cut off when text is large.
      largeTitle:
          context.fc.isApple &&
          MediaQuery.textScalerOf(context).scale(1) <= 1.3,
      grouped: true,
      leading: close == null
          ? null
          : FcBarItem(
              id: 'close',
              label: words.appClose,
              icon: FcIcon.close,
              onPressed: close,
            ),
      search: FcPageSearch(
        controller: _query,
        hint: words.accountsSearch,
        onChanged: (_) => setState(() {}),
      ),
      slivers: [
        if (_query.text.isEmpty && close != null)
          const SliverToBoxAdapter(child: _Lede()),
        if (foundNone)
          SliverToBoxAdapter(
            child: Inset(
              top: FcSpace.x4,
              child: Semantics(
                liveRegion: true,
                child: WholeWords(
                  isInChina
                      ? words.accountsNoneFoundInChina
                      : words.accountsNoneFound,
                  textAlign: TextAlign.center,
                  style: context.type.callout.copyWith(
                    color: context.colors.textSecondary,
                  ),
                ),
              ),
            ),
          ),
        if (onPhone.isNotEmpty) group(words.accountsOnThisPhone, onPhone),
        if (browser.isNotEmpty) group(words.accountsBySignIn, browser),
        if (key.isNotEmpty) group(words.accountsByKey, key),
        group(words.accountsAtHome, home, withOwn: true),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
    );
  }
}

class _Lede extends StatelessWidget {
  const _Lede();

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(horizontal: FcWidth.of(context).margin),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: FcSpace.form),
        child: SizedBox(
          width: double.infinity,
          child: WholeWords(
            context.words.accountsAddText,
            style: context.type.callout.copyWith(
              color: context.colors.textSecondary,
            ),
          ),
        ),
      ),
    ),
  );
}

class _CompanyRow extends StatelessWidget {
  const _CompanyRow(this.company, {required this.onTap, this.builtIn});

  final ProviderView company;
  final VoidCallback onTap;

  /// Set on the entry that stands for this one too.
  final ProviderView? builtIn;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final summary = switch (builtIn) {
      final own? => words.onPhoneSummary(own, company),
      null => words.companySummary(company),
    };
    return FcRow(
      leading: Mark.provider(company.id, name: company.name),
      title: company.isConfigured ? company.name : signInNameOf(company),
      subtitle: company.isConfigured
          ? words.accountsConnectedState
          : summary != null && company.isFreeToTry
          ? words.accountsFreeToTry(summary)
          : summary,
      subtitleTone: company.isConfigured ? FcTone.success : null,
      onTap: onTap,
    );
  }
}

/// Stands where the other rows have a mark.
class _ServerTile extends StatelessWidget {
  const _ServerTile();

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: FcSpace.x8 + FcSpace.x2,
    child: DecoratedBox(
      decoration: ShapeDecoration(
        color: context.colors.fill,
        shape: context.fc.shape.rounded(context.fc.shape.well),
      ),
      child: Center(
        child: FcIconView(
          FcIcon.server,
          size: FcSpace.x5,
          color: context.colors.text,
        ),
      ),
    ),
  );
}
