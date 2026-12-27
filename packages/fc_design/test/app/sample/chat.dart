import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import 'chats.dart';
import 'sample_composer.dart';

class ChatScreen extends StatelessWidget {
  const ChatScreen(this.chat, {super.key});

  final SampleChat chat;

  Widget _user(BuildContext context, String text) {
    final tint = AgentTint.of(context);
    return Align(
      alignment: AlignmentDirectional.centerEnd,
      child: Container(
        margin: const EdgeInsets.only(top: 20, bottom: 12, left: 60),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: ShapeDecoration(
          color: tint.container,
          shape: context.fc.shape.rounded(context.fc.shape.bubble),
        ),
        child: Text(
          text,
          style: context.type.body.copyWith(color: tint.onContainer),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final margin = FcWidth.of(context).margin;
    return AgentTint(
      hue: chat.hue,
      child: FcPage(
        title: chat.agent,
        subtitle: chat.machine,
        titleLeading: AgentOrb(hue: chat.hue, size: 32, state: chat.state),
        onTitleTap: () {},
        items: [
          FcBarItem(
            id: 'new',
            label: 'New chat',
            icon: FcIcon.newChat,
            onPressed: () {},
          ),
          FcBarItem(
            id: 'more',
            label: 'More',
            icon: FcIcon.more,
            menu: [
              FcAction(label: 'Rename', icon: FcIcon.edit, onSelected: () {}),
              FcAction(
                label: 'Delete',
                icon: FcIcon.delete,
                destructive: true,
                section: 1,
                onSelected: () {},
              ),
            ],
          ),
        ],
        bottom: SampleComposer(hint: 'Message ${chat.agent}'),
        child: Builder(
          builder: (context) => ListView(
            reverse: true,
            padding:
                MediaQuery.paddingOf(context) +
                EdgeInsets.symmetric(horizontal: margin),
            children: [
              for (final child in [
                _user(context, 'Can you get us to Lisbon on Friday?'),
                Text(
                  'I found two good ways to get there on Friday:',
                  style: context.type.reading,
                ),
                const SizedBox(height: 10),
                Text(
                  '1. The 9:14 train, 2 h 51 min, €24 each. Two seats together '
                  'are left in the quiet coach.\n'
                  '2. The 11:39 train, 3 h 5 min, €19 each. You would arrive '
                  'after check-in opens.',
                  style: context.type.reading,
                ),
                _user(context, 'The early one. Book it, please.'),
                Text(
                  'Worked for 18 s · 3 steps',
                  style: context.type.callout.copyWith(
                    color: context.colors.textSecondary,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  'The seats are held for ten minutes. I need your OK before I '
                  'pay €48 with the card that ends in 4410.',
                  style: context.type.reading,
                ),
                const SizedBox(height: 12),
              ].reversed)
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: FcSpace.column,
                      minWidth: FcSpace.column,
                    ),
                    child: child is Align
                        ? child
                        : Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: child,
                          ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class ChatDetailsScreen extends StatelessWidget {
  const ChatDetailsScreen({super.key});

  @override
  Widget build(BuildContext context) => FcPage(
    title: 'Details',
    grouped: true,
    slivers: [
      SliverList.list(
        children: const [
          FcSection(
            header: 'Agent',
            children: [
              FcRow(title: 'Model', value: 'Opus'),
              FcRow(title: 'Effort', value: 'High'),
              FcRow(title: 'Runs on', value: 'This phone'),
            ],
          ),
          FcSection(
            header: 'Files',
            children: [
              FcRow(
                title: 'Tickets.pdf',
                subtitle: '84 KB · 14:01',
                icon: FcIcon.document,
              ),
              FcRow(
                title: 'Hotel.pdf',
                subtitle: '120 KB · Yesterday',
                icon: FcIcon.document,
              ),
            ],
          ),
        ],
      ),
    ],
  );
}
