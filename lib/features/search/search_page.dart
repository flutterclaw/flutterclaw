import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/home_bar.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import 'all_agents.dart';
import 'found_view.dart';
import 'matching.dart';
import 'recent_searches.dart';
import 'search_desk.dart';

/// Looks for chats, agents, routines and settings on all machines. A destination
/// on iOS, a page above the others on Android.
class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key});

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  final TextEditingController _field = TextEditingController();
  late final SearchDesk _desk;
  late final RecentSearches _recent;

  @override
  void initState() {
    super.initState();
    _desk = SearchDesk(ref.read(fleetProvider));
    _recent = RecentSearches(ref.read(preferencesProvider));
  }

  @override
  void dispose() {
    _desk.dispose();
    _field.dispose();
    super.dispose();
  }

  void _typed(String text) {
    _desk.look(text);
    setState(() {});
  }

  void _submitted(String text) {
    _recent.add(text);
    _desk.lookNow();
  }

  void _searchFor(String query) {
    _field.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
    FocusManager.instance.primaryFocus?.unfocus();
    _typed(query);
    _desk.lookNow();
  }

  /// On Android the search closes above what was found. On iOS it stays, and the
  /// way back leads to the other hits.
  void _open(Destination destination, Spot spot) {
    _recent.add(_field.text);
    FocusManager.instance.primaryFocus?.unfocus();
    if (context.fc.isApple) {
      context.open(spot);
    } else {
      AppNavigator.of(context).go(destination, [spot]);
    }
  }

  void _openSettings(Spot spot) {
    _recent.add(_field.text);
    FocusManager.instance.primaryFocus?.unfocus();
    context.cover(SettingsCover([spot]));
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final search = SearchWords(_field.text);
    final isApple = context.fc.isApple;
    final agents = [
      if (isApple)
        for (final machine in ref.watch(fleetProvider).machines.watch(context))
          ...machine.agents.all.watch(context),
    ];
    final slivers = [
      if (search.isEmpty) ...[
        if (agents.isNotEmpty)
          SliverToBoxAdapter(
            child: AllAgents(
              agents,
              footer: words.searchInviteText,
              onOpen: (agent) => _open(
                Destination.agents,
                AgentSpot(agent.machineId, agent.id),
              ),
            ),
          ),
        _Before(_recent, isAlone: agents.isEmpty, onSearch: _searchFor),
      ] else
        FoundView(
          search,
          query: _field.text.trim(),
          desk: _desk,
          onOpen: _open,
          onOpenSettings: _openSettings,
        ),
    ];
    if (isApple) {
      return FcPage(
        title: words.appSearch,
        largeTitle: true,
        grouped: true,
        leading: HomeBar.of(context).leading,
        search: FcPageSearch(
          controller: _field,
          hint: words.searchHint,
          onChanged: _typed,
          onSubmitted: _submitted,
        ),
        slivers: slivers,
      );
    }
    // The field stays in reach and is ready to be typed into.
    return FcPage(
      title: words.appSearch,
      grouped: true,
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            // As wide as the hits below it.
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: FcSpace.x4,
                vertical: FcSpace.x2,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: FcSpace.form),
                child: FcSearchField(
                  controller: _field,
                  hint: words.searchHint,
                  autofocus: true,
                  onChanged: _typed,
                  onSubmitted: _submitted,
                ),
              ),
            ),
            Expanded(
              child: CustomScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  ...slivers,
                  SliverPadding(
                    padding: EdgeInsets.only(
                      bottom: MediaQuery.paddingOf(context).bottom + FcSpace.x4,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Before anything is typed: what was searched for last, or what can be found.
class _Before extends StatelessWidget {
  const _Before(this.recent, {required this.onSearch, required this.isAlone});

  final RecentSearches recent;

  /// Nothing else is on the page.
  final bool isAlone;
  final ValueChanged<String> onSearch;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    recent.changes.watch(context);
    final queries = recent.all;
    if (queries.isEmpty) {
      if (!isAlone) return const SliverToBoxAdapter();
      return SliverFillRemaining(
        hasScrollBody: false,
        child: FcEmpty(
          icon: FcIcon.search,
          title: words.searchInvite,
          text: words.searchInviteText,
        ),
      );
    }
    return SliverToBoxAdapter(
      child: FcSection(
        header: words.searchRecent,
        trailing: FcButton(
          label: words.searchForgetAll,
          kind: FcButtonKind.plain,
          size: FcButtonSize.small,
          onPressed: recent.clear,
        ),
        children: [
          for (final query in queries)
            FcRow(
              key: ValueKey(query),
              icon: FcIcon.history,
              title: query,
              onTap: () => onSearch(query),
              disclosure: false,
              trailing: FcIconButton(
                icon: FcIcon.close,
                label: words.searchForget(query),
                quiet: true,
                size: context.fc.isApple
                    ? FcButtonSize.small
                    : FcButtonSize.regular,
                onPressed: () => recent.remove(query),
              ),
            ),
        ],
      ),
    );
  }
}
