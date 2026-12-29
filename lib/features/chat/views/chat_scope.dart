import 'package:fc_client/fc_client.dart';
import 'package:flutter/widgets.dart';

import '../../../app/state/preferences.dart' show PictureLoading;
import '../chat_acts.dart';
import '../lines/live_texts.dart';
import '../lines/work_teller.dart';

/// What the lines of a chat have in common.
class ChatScope extends InheritedWidget {
  const ChatScope({
    required this.acts,
    required this.agent,
    required this.info,
    required this.modelName,
    required this.teller,
    required this.texts,
    required this.pictures,
    required super.child,
    super.key,
  });

  final ChatActs acts;
  final AgentSummary agent;
  final MachineInfo info;
  final String? modelName;
  final WorkTeller teller;
  final LiveTexts texts;

  /// Those from the web that need nobody's word.
  final PictureLoading pictures;

  static ChatScope of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatScope>()!;

  @override
  bool updateShouldNotify(ChatScope oldWidget) =>
      oldWidget.acts != acts ||
      oldWidget.agent != agent ||
      oldWidget.info != info ||
      oldWidget.modelName != modelName ||
      oldWidget.pictures != pictures ||
      oldWidget.teller != teller;
}
