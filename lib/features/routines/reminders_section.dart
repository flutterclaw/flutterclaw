import 'package:fc_client/fc_client.dart' show ChatRef, phoneMachineId;
import 'package:fc_design/fc_design.dart';
import 'package:fc_phone/fc_phone.dart' show PlannedNotice;
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../words/words.dart';
import 'reminder_list.dart';
import 'schedule_words.dart';

/// What the phone is going to remind the user of. A tap opens the chat it came
/// from, and swiping or holding deletes it.
class RemindersSection extends StatefulWidget {
  const RemindersSection(this.list, {super.key});

  final ReminderList list;

  @override
  State<RemindersSection> createState() => _RemindersSectionState();
}

class _RemindersSectionState extends State<RemindersSection>
    with Acting<RemindersSection> {
  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final list = widget.list;
    return FcSection(
      header: words.routinesReminders,
      footer: words.routinesRemindersWhy,
      children: [
        for (final reminder in list.all) _row(context, reminder),
        if (!list.areExact)
          FcRow(
            leading: const FcIconView(FcIcon.warning),
            title: words.routinesRemindersLate,
            subtitle: words.routinesRemindersLateText,
            onTap: () => act(list.allowExact, key: 'exact'),
          ),
      ],
    );
  }

  Widget _row(BuildContext context, PlannedNotice reminder) {
    final words = context.words;
    final time = reminder.time;
    final when = time == null
        ? When.of(context).full(reminder.next)
        : words.cronSchedule(
            '${time.minute} ${time.hour} * * '
            '${[for (final day in reminder.weekdays) day % 7].join(',')}',
            When.of(context),
          );
    final delete = FcAction(
      label: words.appDelete,
      icon: FcIcon.delete,
      destructive: true,
      onSelected: () => _delete(reminder),
    );
    return FcSwipe(
      key: ValueKey(reminder.id),
      trailing: [delete],
      child: FcRow(
        leading: const FcIconView(FcIcon.reminders),
        title: reminder.title,
        maxTitleLines: 2,
        subtitle: switch (reminder.askedBy) {
          final agent? when agent.isNotEmpty => words.routinesFacts(
            when,
            agent,
          ),
          _ => when,
        },
        disclosure: false,
        onTap: switch (reminder.about) {
          (:final agentId, :final sessionId) => () => context.open(
            ChatSpot(
              ChatRef(
                machineId: phoneMachineId,
                agentId: agentId,
                chatId: sessionId,
              ),
            ),
          ),
          null => null,
        },
        menu: [delete],
      ),
    );
  }

  Future<void> _delete(PlannedNotice reminder) async {
    final words = context.words;
    final isSure = await showFcConfirm(
      context,
      title: words.routinesReminderDelete(reminder.title),
      message: words.routinesReminderDeleteText,
      confirm: words.appDelete,
      destructive: true,
    );
    if (!isSure || !mounted) return;
    await act(() => widget.list.remove(reminder), key: reminder.id);
  }
}
