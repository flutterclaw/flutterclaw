import 'package:flutter/foundation.dart';

import '../attachments/attachment.dart';
import 'controller.dart';

typedef _Look = ({
  bool isEmpty,
  bool hasFocus,
  List<FcAttachment> files,
  String? quote,
});

/// Tells when something about a composer changes that the buttons around the field
/// show. Few letters do that, and the field listens to the text by itself.
final class ComposerLook extends ChangeNotifier {
  ComposerLook(this._controller) {
    _last = _now;
    _controller.addListener(_onChange);
    _controller.focusNode.addListener(_onChange);
  }

  final FcComposerController _controller;
  late _Look _last;

  _Look get _now {
    final draft = _controller.draft;
    return (
      isEmpty: draft.isEmpty,
      hasFocus: _controller.focusNode.hasFocus,
      files: draft.attachments,
      quote: draft.quote,
    );
  }

  void _onChange() {
    final now = _now;
    if (now == _last) return;
    _last = now;
    notifyListeners();
  }

  @override
  void dispose() {
    _controller.removeListener(_onChange);
    _controller.focusNode.removeListener(_onChange);
    super.dispose();
  }
}
