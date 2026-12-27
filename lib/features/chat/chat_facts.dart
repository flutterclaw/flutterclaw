import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/services/app_services.dart';

/// What the list of its machine knows about a chat: where it was begun, when it
/// was used, whether it is in the archive. Null until that is known.
final chatSummaryProvider = Provider.autoDispose
    .family<Live<ChatSummary?>, ChatRef>((ref, chat) {
      final found = LiveValue<ChatSummary?>(null);
      ref.onDispose(found.close);
      final machine = ref.watch(fleetProvider).find(chat.machineId);
      if (machine == null) return found;

      final feeds = [
        for (final archived in const [false, true])
          machine.chats(
            ChatFilter(
              agentId: chat.agentId,
              archived: archived,
              origins: ChatOrigin.values.toSet(),
            ),
          ),
      ];
      void look() {
        for (final feed in feeds) {
          for (final summary in feed.state.value.chats) {
            if (summary.ref == chat) {
              found.value = summary;
              return;
            }
          }
        }
      }

      final subscriptions = [
        for (final feed in feeds) feed.state.changes.listen((_) => look()),
      ];
      look();
      ref.onDispose(() {
        for (final subscription in subscriptions) {
          unawaited(subscription.cancel());
        }
        for (final feed in feeds) {
          feed.close();
        }
      });
      return found;
    });
