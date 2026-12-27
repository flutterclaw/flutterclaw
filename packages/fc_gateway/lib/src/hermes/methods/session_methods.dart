import '../wire/method_table.dart';
import '../wire/question_desk.dart';
import 'attachments.dart';
import 'handshake.dart';
import 'interactions.dart';
import 'prompts.dart';
import 'session_create.dart';
import 'session_lists.dart';
import 'session_mutate.dart';
import 'session_open.dart';
import 'session_reads.dart';
import 'side_tasks.dart';
import 'slash.dart';
import 'subagents.dart';
import 'turn_controls.dart';

/// Adds every method about sessions, their prompts and the connection itself.
/// [questions] is read with the first call.
void addSessionMethods(
  MethodTable table, {
  required QuestionDesk Function() questions,
}) {
  addHandshakeMethods(table);
  addSessionCreateMethod(table);
  addSessionOpenMethods(table);
  addSessionListMethods(table);
  addSessionReadMethods(table);
  addSessionMutateMethod(table);
  PromptMethods(questions).addTo(table);
  addTurnControlMethods(table);
  addInteractionMethods(table, questions: questions);
  addAttachmentMethods(table);
  addSlashMethods(table);
  addSubagentMethods(table);
  addSideTaskMethods(table);
}
