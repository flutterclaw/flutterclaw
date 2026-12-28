import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/parts/loaded.dart';
import '../../app/parts/plain_list.dart';
import '../../app/parts/timely.dart';
import '../../app/services/app_services.dart';
import '../../app/state/link_mood.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import 'chat_deeds.dart';
import 'chat_list.dart';
import 'chat_row.dart';
import 'older_chats.dart';

/// Keeps a list of chats open for as long as it is shown.
class WithFeed extends StatefulWidget {
  const WithFeed({
    required this.open,
    required this.builder,
    this.about,
    super.key,
  });

  final ChatFeed Function() open;

  /// Opens another list when this is another one.
  final Object? about;
  final Widget Function(BuildContext context, ChatFeed feed) builder;

  @override
  State<WithFeed> createState() => _WithFeedState();
}

class _WithFeedState extends State<WithFeed> {
  late ChatFeed _feed = widget.open();

  @override
  void didUpdateWidget(WithFeed oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.about == widget.about) return;
    _feed.close();
    _feed = widget.open();
  }

  @override
  void dispose() {
    _feed.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _feed);
}

/// The chats of [feed] with headers for the time, and older ones when the end
/// comes into view. A sliver.
class ChatsSliver extends ConsumerStatefulWidget {
  const ChatsSliver(
    this.feed, {
    required this.machines,
    required this.deeds,
    required this.empty,
    super.key,
  });

  final ChatFeed feed;

  /// Those whose chats these are.
  final List<Machine> machines;
  final ChatDeeds deeds;

  /// In place of the list when there is nothing in it.
  final Widget empty;
  bool get namesMachine => machines.length > 1;

  @override
  ConsumerState<ChatsSliver> createState() => _ChatsSliverState();
}

class _ChatsSliverState extends ConsumerState<ChatsSliver> {
  List<ChatSummary>? _arranged;
  DateTime? _arrangedAt;
  List<ChatLine> _lines = const [];
  Map<ChatRef, int> _places = const {};

  /// The row of each chat, so that a change of one chat builds its row and no
  /// other. What rows say about the time is right before [_rowsUntil].
  final _rows = <ChatRef, ChatRow>{};
  DateTime? _rowsUntil;

  /// Where the clock or its time zone was changed meanwhile, no row is right.
  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(onResume: _rows.clear);
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(ChatsSliver oldWidget) {
    super.didUpdateWidget(oldWidget);
    _rows.clear();
  }

  ChatRow _rowOf(ChatSummary chat, {required bool isLast}) {
    final row = _rows[chat.ref];
    if (row != null && row.chat == chat && row.isLast == isLast) return row;
    return _rows[chat.ref] = ChatRow(
      chat,
      deeds: widget.deeds,
      namesMachine: widget.namesMachine,
      isLast: isLast,
      key: ValueKey(chat.ref),
    );
  }

  void _arrange(List<ChatSummary> chats) {
    final now = ref.read(nowProvider)();
    final day = DateTime(now.year, now.month, now.day);
    if (identical(chats, _arranged) && day == _arrangedAt) return;
    _arranged = chats;
    _arrangedAt = day;
    _lines = arrangeChats(chats, now);
    _places = {
      for (final (index, line) in _lines.indexed)
        if (line case ChatEntry(:final chat)) chat.ref: index,
    };
    _rows.removeWhere((chat, _) => !_places.containsKey(chat));
  }

  @override
  Widget build(BuildContext context) =>
      Timely(staleAfter: _staleAfter, builder: _build);

  /// Asked before the rows are built.
  Duration _staleAfter() {
    final now = ref.read(nowProvider)();
    final wait = listTimesStaleAfter(
      now,
      widget.feed.state.value.chats.map((chat) => chat.lastActiveAt),
    );
    if (!(_rowsUntil?.isAfter(now) ?? false)) _rows.clear();
    _rowsUntil = now.add(wait - listTimesMargin);
    return wait;
  }

  Widget _build(BuildContext context) {
    final state = widget.feed.state.watch(context);
    final moods = {
      for (final machine in widget.machines)
        ref.watch(linkMoodProvider(machine.id)).watch(context),
    };
    final isConnected = moods.every((mood) => mood == LinkMood.fine);
    if (state.chats.isEmpty) {
      return switch (state) {
        // The first page has nothing for this list. It stays while it loads.
        ChatFeedState(hasMore: true) => SliverToBoxAdapter(
          child: OlderChats(widget.feed, count: 0, isConnected: isConnected),
        ),
        ChatFeedState(isLoading: true) => const SliverToBoxAdapter(
          child: _Waiting(),
        ),
        // Nobody can say yet that there is nothing.
        ChatFeedState(isFromCache: true, trouble: null)
            when !moods.any(_isGone) && moods.isNotEmpty =>
          const SliverToBoxAdapter(child: _Waiting()),
        _ when moods.any(_isGone) => const SliverFillRemaining(
          hasScrollBody: false,
          child: _Unknown(),
        ),
        ChatFeedState(:final trouble?) => SliverFillRemaining(
          hasScrollBody: false,
          child: TroubleView(trouble, onRetry: widget.feed.refresh),
        ),
        _ => SliverFillRemaining(hasScrollBody: false, child: widget.empty),
      };
    }
    _arrange(state.chats);
    // Connections are the business of the strips above the list.
    final trouble = isConnected ? state.trouble : null;
    final hasEnd = state.hasMore || trouble != null;
    return SliverList.builder(
      itemCount: _lines.length + (hasEnd ? 1 : 0),
      findChildIndexCallback: (key) =>
          key is ValueKey<ChatRef> ? _places[key.value] : null,
      itemBuilder: (context, index) {
        if (index == _lines.length) {
          return state.hasMore
              ? OlderChats(
                  widget.feed,
                  count: state.chats.length,
                  isConnected: isConnected,
                )
              : ListEnd(
                  context.words.trouble(trouble!),
                  action: context.words.appTryAgain,
                  onPressed: widget.feed.refresh,
                );
        }
        return switch (_lines[index]) {
          ChatHeader(:final span) => PlainHeader(_nameOf(context, span)),
          ChatEntry(:final chat) => _rowOf(
            chat,
            isLast: _lines.elementAtOrNull(index + 1) is! ChatEntry,
          ),
        };
      },
    );
  }

  static bool _isGone(LinkMood mood) =>
      mood != LinkMood.fine && mood != LinkMood.brief;

  String _nameOf(BuildContext context, ChatSpan span) => switch (span) {
    PinnedSpan() => context.words.chatsPinned,
    DaySpan(:final day) => When.of(context).day(day),
    LastDaysSpan() => context.words.chatsLastDays,
    MonthSpan(:final month) => context.words.monthOf(
      month,
      isThisYear: month.year == ref.read(nowProvider)().year,
    ),
    UndatedSpan() => context.words.chatsNoDate,
  };
}

/// Gray shapes, but only if the wait is long enough to notice.
class _Waiting extends StatelessWidget {
  const _Waiting();

  @override
  Widget build(BuildContext context) => const AfterAMoment(
    child: Padding(
      padding: EdgeInsets.only(top: FcSpace.x4),
      child: FcSkeleton.rows(8),
    ),
  );
}

/// In place of an empty list that may only seem to be empty.
class _Unknown extends StatelessWidget {
  const _Unknown();

  @override
  Widget build(BuildContext context) => FcEmpty(
    icon: FcIcon.offline,
    title: context.words.chatsUnknown,
    text: context.words.chatsUnknownText,
  );
}

/// Asks the machines again, and says so when that does not work.
Future<void> refreshChats(BuildContext context, ChatFeed feed) =>
    attempt(context, () async {
      await feed.refresh();
      final state = feed.state.value;
      // An empty list says it in place of the chats.
      if (state.trouble case final trouble? when state.chats.isNotEmpty) {
        throw trouble;
      }
    });
