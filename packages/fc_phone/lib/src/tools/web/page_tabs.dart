import 'dart:async';

import 'browser_page.dart';

/// One page of a conversation. The model knows it by its [number], which no
/// other tab of the conversation ever gets.
final class PageTab {
  PageTab(this.number, this.page);

  final int number;
  final BrowserPage page;
}

/// The tabs of one conversation. There is always one.
final class PageTabs {
  PageTabs(this.refs);

  final PageRefs refs;

  /// In the order they were opened.
  final List<PageTab> all = [];
  late PageTab current;
  Timer? timer;
  int _next = 1;

  /// Whether somebody works on one of them.
  bool get isBusy => all.any((tab) => tab.page.isBusy);

  PageTab? numbered(int number) =>
      all.where((tab) => tab.number == number).firstOrNull;

  /// Makes [page] the current tab.
  PageTab add(BrowserPage page) {
    final tab = PageTab(_next++, page);
    all.add(tab);
    return current = tab;
  }

  /// Takes [tab] out. The one before it becomes the current one.
  void remove(PageTab tab) {
    final at = all.indexOf(tab);
    if (at < 0) return;
    all.removeAt(at);
    if (current == tab && all.isNotEmpty) current = all[at == 0 ? 0 : at - 1];
  }
}
