import 'package:clock/clock.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import 'parts_shots_test.dart' show steps;
import 'samples.dart';
import 'support.dart';

/// A chat as the app shows it: a page with its messages and its composer.
class Conversation extends StatefulWidget {
  const Conversation({
    required this.messages,
    this.agent = 'Molty',
    this.hue = AgentHue.coral,
    this.place = 'This phone',
    this.hint = 'Ask Molty anything',
    this.draft = const FcDraft(),
    this.working = false,
    this.above = const [],
    this.empty,
    super.key,
  });

  final List<Widget> messages;
  final String agent;
  final AgentHue hue;
  final String place;
  final String hint;
  final FcDraft draft;
  final bool working;
  final List<Widget> above;
  final Widget? empty;

  @override
  State<Conversation> createState() => _ConversationState();
}

class _ConversationState extends State<Conversation> {
  late final _composer = FcComposerController(draft: widget.draft);

  @override
  void dispose() {
    _composer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AgentTint(
    hue: widget.hue,
    child: DefaultTextStyle.merge(
      style: const TextStyle(
        fontFamilyFallback: ['Noto Color Emoji', arabicFont],
      ),
      child: FcPage(
        title: widget.agent,
        subtitle: widget.place,
        titleLeading: AgentOrb(
          hue: widget.hue,
          size: 28,
          state: widget.working ? OrbState.working : OrbState.idle,
        ),
        items: [
          FcBarItem(
            id: 'more',
            label: 'More',
            icon: FcIcon.more,
            onPressed: () {},
          ),
        ],
        bottom: FcComposer(
          controller: _composer,
          hint: widget.hint,
          onSend: (_, _) {},
          working: widget.working,
          onStop: () {},
          onTalk: () {},
          onDictate: () {},
          add: [_action('Photos', FcIcon.photos)],
          pill: FcComposerPill(
            label: 'Sonnet 5.6',
            detail: 'High',
            onTap: () {},
          ),
          above: widget.above,
        ),
        child: FcTranscript(
          ids: [for (var i = 0; i < widget.messages.length; i++) '$i'],
          itemBuilder: (context, id) => widget.messages[int.parse(id)],
          empty: widget.empty,
        ),
      ),
    ),
  );
}

FcAction _action(String label, FcIcon icon) =>
    FcAction(label: label, icon: icon, onSelected: () {});

final _actions = [
  _action('Listen', FcIcon.speaker),
  _action('Try again', FcIcon.retry),
];

/// Every conversation by its name.
final conversations = <String, Widget Function()>{
  'short': () => Conversation(
    messages: [
      const FcTimeMark('Today 9:12'),
      const FcUserBubble(text: 'Do I need an umbrella today?'),
      const FcReply(
        agent: 'Molty',
        text:
            'No. It stays dry until about nine in the evening, with up to 24 '
            'degrees. If you are out later than that, take a light jacket.',
      ),
      const FcUserBubble(text: 'And tomorrow?'),
      FcReply(
        agent: 'Molty',
        text:
            'Tomorrow it rains from **11:00 to 14:00**. The rest of the day is '
            'cloudy but dry. ☔️',
        showActions: true,
        time: '9:13',
        actions: _actions,
      ),
    ],
  ),
  'technical': () => Conversation(
    agent: 'Vera',
    hue: AgentHue.cobalt,
    place: 'Studio Mac',
    hint: 'Ask Vera anything',
    messages: [
      const FcUserBubble(
        text: 'Why is the chat slow while a long answer comes in?',
      ),
      FcReply(
        agent: 'Vera',
        text: technicalAnswer,
        showActions: true,
        time: '16:40',
        actions: _actions,
      ),
    ],
  ),
  'work': () => Conversation(
    working: true,
    messages: [
      FcUserBubble(
        text: 'Can you get us to Lisbon on Friday?',
        attachments: [const PaintedImage(AgentHue.sky).attachment('Beach')],
      ),
      const FcWork(id: 'w1', duration: Duration(seconds: 18), entries: steps),
      const FcReply(
        agent: 'Molty',
        text:
            'The **9:14** train has two seats together in the quiet coach, for '
            '24 euros each. Shall I book it?',
      ),
      const FcUserBubble(text: 'Yes, and look for a hotel near the river.'),
      const FcReceipt(
        icon: FcIcon.check,
        text: 'You allowed: 48 euros to Comboios de Portugal',
        time: '14:02',
        tone: FcTone.success,
      ),
      FcFileCard(
        attachment: const FcAttachment(
          id: 'f',
          name: 'Tickets to Lisbon.pdf',
          detail: '84 KB',
        ),
        onOpen: () {},
      ),
      FcLiveWork(
        id: 'live',
        label: 'Comparing hotels near the river',
        startedAt: clock.now().subtract(const Duration(seconds: 12)),
        onStop: () {},
        entries: steps.sublist(1, 3),
      ),
    ],
  ),
  'approval': () => Conversation(
    working: true,
    messages: [
      const FcUserBubble(text: 'Tell Ana that we take the 9:14 train.'),
      const FcReply(
        agent: 'Molty',
        text: 'I wrote it the way you usually write to her.',
      ),
      FcApprovalCard(
        title: 'Molty wants to send a message',
        preview: const FcMessagePreview(
          to: 'Ana · WhatsApp',
          text: 'We take the 9:14 on Friday and are there at half past twelve!',
        ),
        place: 'From this phone',
        undo: FcUndo.impossible,
        onAllow: () {},
        onDeny: () {},
        options: const [
          FcApprovalOption(id: 'chat', label: 'Allow for this chat'),
        ],
      ),
    ],
  ),
  'question': () => Conversation(
    working: true,
    hint: 'Answer Molty',
    messages: [
      const FcUserBubble(text: 'Book the hotel.'),
      const FcWork(id: 'w', duration: Duration(seconds: 6), entries: steps),
      FcQuestionCard(
        questions: const [
          FcQuestion(
            id: 'h',
            text: 'Which one do you like more?',
            options: [
              FcQuestionOption(
                id: '1',
                label: 'Casa do Rio',
                detail: '118 euros, view of the river, breakfast',
              ),
              FcQuestionOption(
                id: '2',
                label: 'Hotel Alfama',
                detail: '96 euros, five minutes from the station',
              ),
            ],
          ),
        ],
        onAnswer: (_) {},
        onSkip: () {},
      ),
    ],
  ),
  'failure': () => Conversation(
    messages: [
      const FcUserBubble(text: 'Sum up the meeting from this morning.'),
      const FcReply(
        agent: 'Molty',
        text:
            'The team agreed on three things. First, the new prices start on 1 '
            'March. Second,',
        note: 'Cut short',
      ),
      FcFailure(
        title: 'The key for Anthropic is no longer valid',
        text: 'It may have been deleted or replaced in the console.',
        action: 'Update key',
        onAction: () {},
        other: 'Choose another model',
        onOther: () {},
      ),
    ],
  ),
  'offline': () => Conversation(
    agent: 'Vera',
    hue: AgentHue.cobalt,
    place: 'Studio Mac',
    hint: 'Ask Vera anything',
    draft: const FcDraft(text: 'And close the old branch'),
    messages: [
      const FcUserBubble(text: 'Is the build green?'),
      const FcReply(agent: 'Vera', text: 'Yes. All 412 tests passed.'),
      FcUserBubble(
        text: 'Then merge it, please.',
        state: FcSendState.waiting,
        onEdit: () {},
        onDiscard: () {},
      ),
      FcUserBubble(
        text: 'And tell the others.',
        state: FcSendState.waiting,
        onEdit: () {},
        onDiscard: () {},
      ),
    ],
    above: [
      FcConnectionStrip(
        text:
            "Studio Mac isn't answering. Your messages will be sent when it's "
            'back.',
        action: 'Fix connection',
        onAction: () {},
      ),
    ],
  ),
  'streaming': () => Conversation(
    agent: 'Vera',
    hue: AgentHue.cobalt,
    place: 'Studio Mac',
    hint: 'Ask Vera anything',
    working: true,
    messages: [
      const FcUserBubble(text: 'How do I limit how often it is built?'),
      FcReply.live(
        agent: 'Vera',
        stream: FcReplyStream(
          text: technicalAnswer.substring(
            0,
            technicalAnswer.indexOf('Timer(pace'),
          ),
        ),
      ),
    ],
  ),
  'empty': () => Conversation(
    messages: const [],
    empty: FcChatEmpty(
      greeting: 'Good morning, Ana',
      suggestions: [
        FcSuggestion(
          label: 'Plan my day',
          detail: 'From your calendar and reminders',
          icon: FcIcon.calendar,
          onTap: () {},
        ),
        FcSuggestion(
          label: 'Find a photo',
          detail: 'The menu from last Friday',
          icon: FcIcon.photos,
          onTap: () {},
        ),
        FcSuggestion(
          label: 'Write to someone',
          icon: FcIcon.message,
          onTap: () {},
        ),
      ],
    ),
  ),
  'arabic': () => Conversation(
    agent: 'مولتي',
    place: 'هذا الهاتف',
    hint: 'اسأل مولتي أي شيء',
    messages: [
      const FcUserBubble(text: 'هل أحتاج إلى مظلة اليوم؟'),
      const FcReply(
        agent: 'مولتي',
        text:
            'لا، سيبقى الجو جافًا حتى التاسعة مساءً. شغّل `flutter test` بعد '
            'ذلك:\n\n- درجة الحرارة **24** مئوية\n- رياح خفيفة\n\n'
            '```bash\nflutter test --coverage\n```',
      ),
      FcApprovalCard(
        title: 'مولتي يريد إرسال رسالة',
        preview: const FcMessagePreview(
          to: 'Ana · WhatsApp',
          text: 'سنصل في السابعة!',
        ),
        place: 'من هذا الهاتف',
        undo: FcUndo.impossible,
        onAllow: () {},
        onDeny: () {},
        allowLabel: 'السماح مرة',
        denyLabel: 'عدم السماح',
      ),
    ],
  ),
};
