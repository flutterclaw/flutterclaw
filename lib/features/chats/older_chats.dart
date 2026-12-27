import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/plain_list.dart';
import '../../words/words.dart';

/// What came of loading more.
enum MoreChats {
  /// There are other chats than before, or certainly no more.
  came,

  /// Nothing on many pages. There may be something on the next ones.
  notYet,
  failed,
}

/// So many pages without a chat for the list are loaded in a row.
const int mostEmptyPages = 10;

/// Loads [feed] further until something comes.
///
/// A page can have nothing for this list, because the machine does not know the
/// filter: fifty runs of a routine in a row are no chats of the user. Then the
/// next one is needed, but not for ever, because a machine can promise more than
/// it has.
Future<MoreChats> loadMoreChats(
  ChatFeed feed, {
  bool Function()? isWanted,
}) async {
  final before = feed.state.value.chats.length;
  for (var i = 0; i < mostEmptyPages; i++) {
    try {
      await feed.loadMore();
    } on Exception {
      return MoreChats.failed;
    }
    // It did nothing if the list was loading already.
    if (feed.state.value.isLoading) {
      await feed.state.changes.firstWhere(
        (state) => !state.isLoading,
        orElse: () => feed.state.value,
      );
    }
    final state = feed.state.value;
    if (state.chats.length != before) return MoreChats.came;
    if (state.trouble != null) return MoreChats.failed;
    if (!state.hasMore) return MoreChats.came;
    if (!(isWanted?.call() ?? true)) break;
  }
  return MoreChats.notYet;
}

/// The end of a list that goes on. Loads more as soon as it is built, which is
/// shortly before it can be seen, if the list is lazy.
class OlderChats extends StatefulWidget {
  const OlderChats(
    this.feed, {
    required this.count,
    this.isConnected = true,
    super.key,
  });

  final ChatFeed feed;

  /// How many there are. Another number means that the end was reached again.
  final int count;

  /// Whether all machines of the list can be asked.
  final bool isConnected;

  @override
  State<OlderChats> createState() => _OlderChatsState();
}

class _OlderChatsState extends State<OlderChats> {
  /// Null while it is loading.
  MoreChats? _outcome;
  int _run = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(OlderChats oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.count != widget.count || oldWidget.feed != widget.feed) {
      _load();
    }
  }

  void _load() {
    final run = ++_run;
    _outcome = null;
    bool isWanted() => mounted && run == _run;
    // Loading changes the list, which is being built right now.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!isWanted()) return;
      final outcome = await loadMoreChats(widget.feed, isWanted: isWanted);
      // Trying again by itself would never end.
      if (isWanted()) setState(() => _outcome = outcome);
    });
  }

  void _goOn() => setState(_load);

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return switch (_outcome) {
      MoreChats.notYet when widget.isConnected => ListEnd(
        widget.count == 0 ? words.chatsNoneRecent : null,
        action: words.chatsShowOlder,
        onPressed: _goOn,
      ),
      MoreChats.notYet || MoreChats.failed => ListEnd(
        words.chatsOlderFailed,
        action: words.appTryAgain,
        onPressed: _goOn,
      ),
      MoreChats.came || null => const Padding(
        padding: EdgeInsets.all(FcSpace.x5),
        child: Center(child: FcSpinner()),
      ),
    };
  }
}
