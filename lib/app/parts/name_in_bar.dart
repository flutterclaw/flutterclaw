import 'package:flutter/widgets.dart';

/// For a page that begins with the name of what it is about: the bar says the name
/// as soon as the page does not, and nothing until then.
mixin NameInBar<T extends StatefulWidget> on State<T> {
  /// Of the page.
  final scroll = ScrollController();

  /// What the page begins with, and the name in it.
  final headKey = GlobalKey();
  final nameKey = GlobalKey();

  bool _isGone = false;

  String inBar(String name) => _isGone ? name : '';

  @override
  void initState() {
    super.initState();
    scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    final name = nameKey.currentContext?.findRenderObject();
    final head = headKey.currentContext?.findRenderObject();
    if (name is! RenderBox || head == null) return;
    final end = name.localToGlobal(Offset(0, name.size.height), ancestor: head);
    final isGone = scroll.offset > end.dy;
    if (isGone != _isGone) setState(() => _isGone = isGone);
  }
}
