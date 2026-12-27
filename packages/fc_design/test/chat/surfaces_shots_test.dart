import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

/// Pictures of the pages without messages: build/shots/chat/{empty,voice}_*.png.
void main() {
  final suggestions = [
    FcSuggestion(
      label: 'Plan my day',
      detail: 'From your calendar and reminders',
      icon: FcIcon.calendar,
      onTap: () {},
    ),
    FcSuggestion(
      label: 'Find a photo',
      detail: '"The menu from last Friday"',
      icon: FcIcon.photos,
      onTap: () {},
    ),
    FcSuggestion(label: 'Send a message', icon: FcIcon.message, onTap: () {}),
    FcSuggestion(label: 'Look something up', icon: FcIcon.web, onTap: () {}),
  ];
  final looks = [
    ...FcLook.basics,
    FcLook.hard[0],
    FcLook.hard[1],
    const FcLook(DesignLanguage.cupertino, size: Size(1024, 768)),
  ];

  testWidgets('empty', (tester) async {
    await tester.shootChat(
      'empty',
      FcChatEmpty(
        greeting: 'Good morning, Ana',
        detail: 'Molty runs on this phone',
        suggestions: suggestions,
      ),
      looks: looks,
    );
  });

  testWidgets('voice', (tester) async {
    await tester.shootChat(
      'voice',
      FcVoiceView(
        state: FcVoiceState.speaking,
        level: const AlwaysStopped(0.6),
        captions: const [
          FcCaption('What is the weather going to be like?', isUser: true),
          FcCaption(
            'Warm and dry until the evening. Take a jacket if you stay out '
            'late: it gets windy at the river.',
          ),
        ],
        onMute: (_) {},
        onSpeaker: (_) {},
        speaker: true,
        onCaptions: (_) {},
        onKeyboard: () {},
        onEnd: () {},
        onInterrupt: () {},
        interruptHint: 'Tap to interrupt',
      ),
      looks: looks,
      settle: false,
    );
  });
}

class AlwaysStopped implements ValueListenable<double> {
  const AlwaysStopped(this.value);

  @override
  final double value;

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
