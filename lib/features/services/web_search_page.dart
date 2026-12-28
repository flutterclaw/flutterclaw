import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/parts/phone_gate.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'web_search_sheet.dart';
import 'web_search_words.dart';

/// Who finds things on the web for the agents of this phone.
class WebSearchPage extends StatelessWidget {
  const WebSearchPage({super.key});

  @override
  Widget build(BuildContext context) =>
      PhoneGate(title: context.words.servicesSearch, child: const _Search());
}

class _Search extends ConsumerStatefulWidget {
  const _Search();

  @override
  ConsumerState<_Search> createState() => _SearchState();
}

/// How the last search went, and with which service.
typedef _Outcome = ({SearchService by, int? results, Trouble? trouble});

class _SearchState extends ConsumerState<_Search> with Acting {
  _Outcome? _outcome;

  WebSearch get _web => ref.read(thisPhoneProvider).webSearch;

  /// Asks for what [service] lacks first, so that nothing is chosen that cannot
  /// search.
  Future<void> _choose(SearchService service) async {
    if (!_web.state.value.isSetUp(service)) {
      final isSetUp = await setUpSearch(context, service);
      if (!isSetUp || !mounted) return;
      if (await _pick(service)) await _tryOut();
      return;
    }
    await _pick(service);
  }

  Future<bool> _pick(SearchService service) {
    setState(() => _outcome = null);
    return act(() => _web.choose(service), key: service);
  }

  Future<void> _change(SearchService service) async {
    final isSaved = await setUpSearch(context, service);
    if (!isSaved || !mounted) return;
    setState(() => _outcome = null);
    if (_web.state.value.answering == service) await _tryOut();
  }

  Future<void> _tryOut() async {
    final by = _web.state.value.answering;
    if (by == null) return;
    final word = context.words.servicesSearchTryWord;
    setState(() => _outcome = null);
    await act(() async {
      final _Outcome outcome;
      try {
        final results = await _web.tryOut(word);
        outcome = (by: by, results: results, trouble: null);
      } on Trouble catch (trouble) {
        if (mounted) {
          setState(() => _outcome = (by: by, results: null, trouble: trouble));
        }
        return;
      }
      if (mounted) setState(() => _outcome = outcome);
    }, key: 'try');
  }

  /// Takes the key or the address away. If it was the one that was chosen, the
  /// phone chooses again, because nothing could be found without it.
  Future<void> _remove(SearchService service) async {
    final words = context.words;
    final name = words.searchService(service);
    final sure = await showFcConfirm(
      context,
      title: service.needsKey
          ? words.servicesSearchRemoveKey(name)
          : words.servicesSearchRemoveOwn,
      message: words.servicesSearchRemoveText,
      confirm: words.appRemove,
      destructive: true,
    );
    if (!sure || !mounted) return;
    setState(() => _outcome = null);
    await act(() async {
      if (_web.state.value.chosen == service) {
        await _web.choose(SearchService.automatic);
      }
      service.needsKey
          ? await _web.removeKey(service)
          : await _web.setServer(null);
    }, key: service);
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final state = ref.watch(thisPhoneProvider).webSearch.state.watch(context);
    final answering = state.answering;
    final stored = [
      for (final service in SearchService.values)
        if (service.needsKey || service == SearchService.ownServer)
          if (state.isSetUp(service)) service,
    ];
    return FcPage(
      title: words.servicesSearch,
      grouped: true,
      slivers: [
        if (answering == null)
          SliverToBoxAdapter(
            child: _CannotSearch(state: state, onFix: _fix),
          ),
        SliverToBoxAdapter(
          child: FcSection(
            header: words.servicesSearchWho,
            footer: words.servicesSearchWhoText,
            children: [
              for (final service in SearchService.values)
                FcCheckRow.single(
                  title: words.searchService(service),
                  subtitle: words.aboutSearchService(service, state),
                  selected: state.chosen == service,
                  onTap: () => unawaited(_choose(service)),
                ),
            ],
          ),
        ),
        if (stored.isNotEmpty)
          SliverToBoxAdapter(
            child: FcSection(
              header: words.servicesSearchStored,
              children: [for (final service in stored) _stored(service, state)],
            ),
          ),
        if (answering != null)
          SliverToBoxAdapter(
            child: FcSection(
              footer: words.servicesSearchTryText(words.servicesSearchTryWord),
              children: [
                FcRow(
                  icon: FcIcon.search,
                  title: words.servicesSearchTry,
                  subtitle: _said(words, answering),
                  subtitleTone: switch (_outcome) {
                    null => null,
                    (by: _, results: _, trouble: _?) => FcTone.danger,
                    _ => FcTone.success,
                  },
                  disclosure: false,
                  busy: isBusy('try'),
                  onTap: () => unawaited(_tryOut()),
                ),
              ],
            ),
          ),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
    );
  }

  void _fix() =>
      unawaited(_choose(_web.state.value.chosen ?? SearchService.automatic));

  /// Who searches now, or how the last search went.
  String _said(Words words, SearchService answering) => switch (_outcome) {
    null => words.servicesSearchNow(words.searchService(answering)),
    (:final trouble?, :final by, results: _) => words.searchTrouble(
      trouble,
      by,
    ),
    (:final by, :final results, trouble: _) => words.servicesSearchFound(
      results ?? 0,
      words.searchService(by),
    ),
  };

  Widget _stored(SearchService service, WebSearchState state) {
    final words = context.words;
    final name = words.searchService(service);
    return FcRow(
      icon: service.needsKey ? FcIcon.key : FcIcon.link,
      title: service.needsKey ? words.servicesSearchKeyOf(name) : name,
      subtitle: service.needsKey
          ? words.servicesKeySaved
          : '\u2066${state.server}\u2069',
      busy: isBusy(service),
      trailing: FcIconButton(
        icon: FcIcon.delete,
        label: service.needsKey
            ? words.servicesSearchRemoveKey(name)
            : words.servicesSearchRemoveOwn,
        onPressed: () => unawaited(_remove(service)),
      ),
      onTap: () => unawaited(_change(service)),
    );
  }
}

/// The chosen service lacks its key, such as after a backup came back, which
/// holds no keys.
class _CannotSearch extends StatelessWidget {
  const _CannotSearch({required this.state, required this.onFix});

  final WebSearchState state;
  final VoidCallback onFix;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final margin = FcWidth.of(context).margin;
    return Padding(
      padding: EdgeInsets.fromLTRB(margin, FcSpace.x4, margin, 0),
      child: FcBanner(
        tone: FcTone.danger,
        text: switch (state.chosen) {
          null => words.servicesSearchUnknown,
          SearchService.ownServer => words.servicesSearchNoOwn,
          final service => words.servicesSearchNoKey(
            words.searchService(service),
          ),
        },
        action: switch (state.chosen) {
          null => words.servicesSearchAutoUse,
          SearchService.ownServer => words.servicesSearchEnterOwn,
          _ => words.servicesEnterKey,
        },
        onAction: onFix,
      ),
    );
  }
}
