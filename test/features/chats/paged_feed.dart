import 'package:fc_client/fc_client.dart';

/// A list that comes page by page, as from a real machine: nothing happens while
/// it is loading, and a page can have no chat for this list.
final class PagedFeed implements ChatFeed {
  PagedFeed(
    this.pages, {
    this.isEndless = false,
    this.isCut = false,
    this.at,
    this.failure,
  }) {
    if (failure case final Trouble trouble) {
      _say(trouble: trouble);
    } else {
      _put(1);
    }
  }

  /// How many chats each page has. The first one is there already, or has failed
  /// already.
  final List<int> pages;

  /// Says for ever that there is more.
  final bool isEndless;

  /// Says that there may be more, which cannot be loaded.
  final bool isCut;

  /// When the chats were used last.
  final DateTime? at;

  int asked = 0;
  int refreshed = 0;
  int _loaded = 1;

  /// What goes wrong from now on.
  Exception? failure;

  /// Whether [failure] is thrown, not told in the state.
  bool throws = false;
  bool isClosed = false;

  @override
  final LiveValue<ChatFeedState> state = LiveValue(const ChatFeedState());

  void _put(int loaded) {
    _loaded = loaded;
    final count = pages.take(loaded).fold(0, (sum, page) => sum + page);
    _say(
      chats: [
        for (var i = 0; i < count; i++)
          ChatSummary(
            ref: ChatRef(machineId: 'phone', agentId: 'default', chatId: 'c$i'),
            title: 'Chat $i',
            lastActiveAt: at,
          ),
      ],
    );
  }

  void _say({
    List<ChatSummary>? chats,
    bool isLoading = false,
    Trouble? trouble,
  }) {
    if (isClosed) return;
    state.value = ChatFeedState(
      chats: chats ?? state.value.chats,
      hasMore: isEndless || _loaded < pages.length,
      isCut: isCut,
      isLoading: isLoading,
      trouble: trouble,
    );
  }

  Future<void> _load(int upTo) async {
    _say(isLoading: true);
    await Future<void>.delayed(const Duration(milliseconds: 1));
    if (isClosed) return;
    switch (failure) {
      case null:
        _put(upTo);
      case final error when throws:
        _say();
        throw error;
      case final error:
        _say(trouble: error is Trouble ? error : null);
    }
  }

  @override
  Future<void> loadMore() async {
    if (state.value.isLoading || !state.value.hasMore || isClosed) return;
    asked++;
    await _load(_loaded + 1);
  }

  @override
  Future<void> refresh() async {
    refreshed++;
    await _load(1);
  }

  @override
  void close() {
    isClosed = true;
    state.close();
  }
}
