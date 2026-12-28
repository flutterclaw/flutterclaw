import 'package:fc_runtime/fc_runtime.dart';

import 'chat_lines.dart';

/// Stores a chat under a name that belongs to it, so that a second attempt finds
/// it. It takes the place of the chat [replaces]. Returns its id.
Future<String> bringBackChat(
  ClawRuntime runtime,
  String agentId,
  String request,
  SavedChat chat,
  List<MessageRecord> messages, {
  required String? replaces,
}) async {
  final sessions = runtime.sessions;
  Future<MutationReceipt> change(
    String id,
    String name,
    SessionChange change,
  ) => sessions.mutate(
    SessionMutation(sessionId: id, requestId: '$request-$name', change: change),
    by: Principal.owner,
  );
  final id = replaces == null
      ? await _createChat(runtime, agentId, request, chat)
      : (await change(
          replaces,
          'after',
          const ResetSession(),
        )).targetSessionId!;
  // All of them are stored together or none.
  if (sessions.messages(id, const MessageQuery(limit: 1)).total == 0) {
    await sessions.append(id, messages);
  }
  if (replaces != null) {
    await change(id, 'model', ChangeModel(chat.model));
    await change(id, 'effort', ChangeEffort(chat.effort));
  }
  await change(
    id,
    'listing',
    ChangeListing(
      title: replaces == null ? null : chat.title,
      isPinned: chat.isPinned,
      isArchived: chat.isArchived,
      isUnread: false,
    ),
  );
  return id;
}

/// The chat goes on in its messenger, unless another one has begun there.
Future<String> _createChat(
  ClawRuntime runtime,
  String agentId,
  String request,
  SavedChat chat,
) async {
  Future<String> create(ChatPlace? place) async {
    final session = await runtime.sessions.create(
      NewSession(
        requestId: request,
        agentId: agentId,
        source: chat.source,
        title: chat.title,
        model: chat.model,
        effort: chat.effort,
        contactName: chat.contactName,
        isHidden: chat.isHidden,
        key: place?.key,
        chatId: place?.chatId,
        chatType: place?.chatType,
        threadId: place?.threadId,
      ),
      by: Principal.owner,
    );
    return session.id;
  }

  final place = chat.place;
  // Nobody would look for it under the id the agent had.
  if (place == null || !place.key.startsWith('agent:$agentId:')) {
    return create(null);
  }
  try {
    return await create(place);
  } on RuntimeRefusal catch (refusal) {
    if (refusal.reason != RefusalReason.admissionConflict) rethrow;
    return create(null);
  }
}
