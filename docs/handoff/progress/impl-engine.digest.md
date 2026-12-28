# Digest of the interrupted transcript

Files written or edited (times):
- engine/texts.dart (1)
- system_prompt.dart (1)
- local_time.dart (1)
- history.dart (1)
- tokens.dart (1)
- engine/parts.dart (1)
- engine/feed.dart (1)
- engine/lease_keeper.dart (1)
- engine/accounting.dart (1)
- user_message.dart (1)
- model_call.dart (1)
- turn.dart (1)
- model_step.dart (1)
- side_call.dart (1)
- compaction_plan.dart (1)
- summary_text.dart (1)
- compactor.dart (1)
- loop_guard.dart (1)
- tool_round.dart (1)
- turn_trace.dart (1)
- turn_end.dart (1)
- turn_runner.dart (1)
- recovery.dart (1)
- titles.dart (1)
- notices.dart (1)
- scheduler.dart (1)
- prompts.dart (1)
- interactions.dart (1)
- subagents.dart (1)
- sessions.dart (1)
- session_mutations.dart (1)
- answer_rows.dart (1)
- fakes.dart (1)
- engine.dart (1)
- ../turn_test.dart (1)
- /tmp/claude-0/s/995877524076/scratchpad/engine/t.sh (1)
- turn_test.dart (1)
- tools_test.dart (1)
- stop_test.dart (1)
- queue_test.dart (1)
- crash_test.dart (1)
- /tmp/claude-0/s/995877524076/scratchpad/engine/r.sh (1)
- support/client_view.dart (1)
- snapshot_test.dart (1)
- /tmp/claude-0/s/995877524076/scratchpad/engine/dbg.py (1)
- interactions_test.dart (1)
- prompt_test.dart (1)
- compaction_test.dart (1)
- sessions_test.dart (1)
- subagents_test.dart (1)
- test/store/turn_state_test.dart (1)

## What it said, in order
- I'll start by reading the brief.
- Now the audit documents.
- I'll re-open the contracts I program against, so the signatures are exact.
- Contracts are fresh again. Two last checks (energy rules for turns, unread computation), then I write the engine.
- Design is settled. I'll adjust the tool-start bookkeeping (delete on finish, so repeated call ids cannot hide a crash) and write the engine's lower layers.
- Now I split `model_step.dart` (decisions vs. what gets stored) and the mutation receipt codec, and fix the delete-with-running-children path.
- Now queue, crash and snapshot tests.
- Subagent and compaction tests pass; fix the constructor calls.
- The engine and store tests are green. Next are the final checks: em dashes in comments, formatting, a larger seed run of the snapshot property, and leftovers from the loop guard I removed.
- You've hit your 5-hour limit · resets 3:50am (UTC)

## Last 30 steps

### Bash
 :: cd /home/user/flutterclaw/packages/fc_runtime; python3 - <<'EOF'
p='lib/src/engine/model_call.dart'
s=open(p).read()
s=s.replace("""      if (result.isCompleted) return;
      result.complete(value);
""","""      if (result.isCompleted) return;
      _isOver = true;
      result.complete(value);
""")
s=s.replace("""  String _held = '';

""","""  String _held = '';

  /// Every event can make a listener stop the call. Nothing may be shown after
  /// that, because the result does not contain it.
  bool _isOver = false;

""",1)
s=s.replace("""      case TextDelta(:final text):
        _feed.clearWaiting();
        _say(text);
      case ReasoningDelta(:final text):
        _feed.clearWaiti
-> 125:          ..drafted(name);
Analyzing engine, store, engine, store...
No issues found!
00:00 +0: a client that joins at any time sees what the others see
01:18 +0 -1: a client that joins at any time sees what the others see [E]
  Expected: 'user: prompt 0\n'
              'assistant: word word word word \n'
              'queue [] , prompts {}, ""'
    Actual: 'user: prompt 0\n'
              'queue [] , prompts {}, ""'
     Which: is different.
            Expected: ... prompt 0\nassistant: ...
              Actual: ... prompt 0\nqueue [] , ...
                                    ^
             Differ at offset 16
  seed 2390
  
  package:matcher                       expect
  test/engine/snapshot_test.dart 101:7  _run.check
  test/engine/snapshot_test.dart 116:9  _run
  ===== asynchronous gap ===========================
  test/engine/snapshot_test.dart 31:7   main.<fn>
  
01:19 +0 -

### Bash
 :: cd /home/user/flutterclaw/packages/fc_runtime; cat > /tmp/claude-0/s/995877524076/scratchpad/engine/dbg.py <<'EOF'
import sys
p='/home/user/flutterclaw/packages/fc_runtime/test/engine/snapshot_test.dart'
s=open('/tmp/claude-0/s/995877524076/scratchpad/engine/snapshot_backup.dart').read()
seed=int(sys.argv[1])
s=s.replace("var seed = 0; seed < 60",f"var seed = {seed}; seed < {seed+1}")
s=s.replace("  void check() {\n","""  void dump() {
            final all = engine.events.where((e) => e.sessionId == session.id).toList();
            for (final e in all) {
              print('$seed ${e.cursor} ${e.runtimeType} ${e is TextStreamed ? '${e.segment} ${e.offset} ${e.text}' : e is SegmentSeal
-> Analyzing engine, store, engine, store...
   info - test/engine/snapshot_test.dart:102:7 - Don't invoke 'print' in production code. Try using a logging framework. - avoid_print
   info - test/engine/snapshot_test.dart:115:7 - Don't invoke 'print' in production code. Try using a logging framework. - avoid_print
2 issues found.
00:00 +0: a client that joins at any time sees what the others see
00:00 +0 -1: a client that joins at any time sees what the others see [E]
  Expected: 'user: prompt 0\n'
              'assistant: word word word word \n'
              'queue [] , prompts {}, ""'
    Actual: 'user: prompt 0\n'
              'queue [] , prompts {}, ""'
     Which: is different.
            Expected: ... prompt 0\nassistant: ...
              Actual: ... prompt 0\nqueue [] , ...
                                    ^
             Differ at offset 16
  seed 2390
  
  package:matcher

### Bash
 :: cd /home/user/flutterclaw/packages/fc_runtime; python3 - <<'EOF'
p='test/engine/support/client_view.dart'
s=open(p).read()
s=s.replace("""  void _add(MessageRecord message) {
    _known.add(message.id);
""","""  void _add(MessageRecord message) {
    // A hidden piece of an answer can become the reply later on.
    if (message.displayKind == 'hidden') return;
    _known.add(message.id);
""")
open(p,'w').write(s)
EOF
cp /tmp/claude-0/s/995877524076/scratchpad/engine/snapshot_backup.dart test/engine/snapshot_test.dart; sed -i 's/seed < 60/seed < 8000/' test/engine/snapshot_test.dart;  timeout -s KILL 118 /tmp/claude-0/s/995877524076/scratchpad/engine/tl.sh test/engine/snapshot_test.dart 2>
-> Analyzing engine, store, engine, store...
No issues found!
00:00 +0: a client that joins at any time sees what the others see
01:40 +0 -1: a client that joins at any time sees what the others see [E]
  TimeoutException after 0:01:40.000000: Test timed out after 1 minutes, 40 seconds.
  dart:isolate  _RawReceivePort._handleMessage
  
  Bad state: This database has already been closed
  package:sqlite3/src/implementation/database.dart 74:7    DatabaseImplementation.ensureOpen
  package:sqlite3/src/implementation/database.dart 379:5   DatabaseImplementation._prepareInternal
  package:sqlite3/src/implementation/database.dart 493:19  DatabaseImplementation.prepare
  package:sqlite3/src/ffi/implementation.dart 180:18       FfiDatabaseImplementation.prepare
  package:fc_runtime/src/store/state_db.dart 91:23         StateDb._prepare
  package:fc_runtime/src/store/state_db.dart 103:18        Stat

### Bash
 :: cd /home/user/flutterclaw/packages/fc_runtime; cp /tmp/claude-0/s/995877524076/scratchpad/engine/snapshot_backup.dart test/engine/snapshot_test.dart; sed -i 's/var seed = 0; seed < 60/var seed = 5000; seed < 9000/' test/engine/snapshot_test.dart;  timeout -s KILL 118 /tmp/claude-0/s/995877524076/scratchpad/engine/tl.sh test/engine/snapshot_test.dart 2>&1 | grep -v "^$\|No title" | cut -c1-700 | head -40;  cp /tmp/claude-0/s/995877524076/scratchpad/engine/snapshot_backup.dart test/engine/snapshot_test.dart
-> Analyzing engine, store, engine, store...
No issues found!
00:00 +0: a client that joins at any time sees what the others see
01:40 +0 -1: a client that joins at any time sees what the others see [E]
  TimeoutException after 0:01:40.000000: Test timed out after 1 minutes, 40 seconds.
  dart:isolate  _RawReceivePort._handleMessage
  
  Bad state: This database has already been closed
  package:sqlite3/src/implementation/database.dart 74:7    DatabaseImplementation.ensureOpen
  package:sqlite3/src/implementation/database.dart 379:5   DatabaseImplementation._prepareInternal
  package:sqlite3/src/implementation/database.dart 493:19  DatabaseImplementation.prepare
  package:sqlite3/src/ffi/implementation.dart 180:18       FfiDatabaseImplementation.prepare
  package:fc_runtime/src/store/state_db.dart 91:23         StateDb._prepare
  package:fc_runtime/src/store/state_db.dart 103:18        Stat

### Bash
 :: cd /home/user/flutterclaw/packages/fc_runtime/test/engine; grep -n "class ClarifyQuestion" -A22 ../../lib/src/api/interaction.dart; grep -n "enum ApprovalChoice\|enum AnswerStatus\|enum PromptSettledBy" -A14 ../../lib/src/api/interaction.dart | head -60; cat > interactions_test.dart <<'EOF'
import 'dart:async';

import 'package:fc_runtime/src/kernel/ports.dart';

import 'support/engine.dart';

const Principal _ana = Principal(
  id: 'telegram:7',
  surface: Surface.directMessage,
  label: 'Ana',
);
const Principal _group = Principal(
  id: 'telegram:-9',
  surface: Surface.group,
  label: 'Somebody',
);

Matcher _refused(RefusalReason reason) => throwsA(
  isA<RuntimeRefusal>().having((r
-> 81:final class ClarifyQuestion {
82-  const ClarifyQuestion({
83-    required this.id,
84-    required this.text,
85-    this.choices = const [],
86-    this.allowsSeveral = false,
87-  });
88-
89-  final String id;
90-  final String text;
91-  final List<String> choices;
92-  final bool allowsSeveral;
93-}
94-
95-/// The agent asks the user something.
96-final class ClarifyPrompt extends OpenPrompt {
97-  const ClarifyPrompt({
98-    required super.id,
99-    required super.sessionId,
100-    required super.agentId,
101-    required super.generation,
102-    required super.createdAt,
103-    required this.questions,
5:enum ApprovalChoice {
6-  once,
7-  session,
8-  always,
9-  deny;
10-
11-  static ApprovalChoice? tryParse(String text) {
12-    for (final choice in values) {
13-      if (choice.name == text) return choice;
14-    }
15-    return null;
16-  }
17-}
18-
19-/// Something t

### Bash
 :: cd /home/user/flutterclaw/packages/fc_runtime; python3 - <<'EOF'
p='test/engine/support/engine.dart'
s=open(p).read()
a=s.index("    for (var i = 0; i < 2000; i++) {")
b=s.index("    fail('It never happened")
s=s[:a]+"""    final watch = Stopwatch()..start();
    while (watch.elapsedMilliseconds < 3000) {
      if (condition()) return;
      await Future<void>.delayed(Duration.zero);
    }
"""+s[b:]
open(p,'w').write(s)
EOF
cat lib/src/engine/compactor.dart lib/src/engine/compaction_plan.dart
-> import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:logging/logging.dart';

import '../api/event.dart';
import '../api/session.dart';
import '../kernel/kernel.dart';
import '../store/message_store.dart';
import 'accounting.dart';
import 'compaction_plan.dart';
import 'lease_keeper.dart';
import 'local_time.dart';
import 'parts.dart';
import 'side_call.dart';
import 'summary_text.dart';
import 'texts.dart';
import 'tokens.dart';
import 'turn.dart';

final Logger _log = Logger('fc.engine.compaction');

/// Keeps conversations inside the context window of their model.
///
/// The session keeps its id. The replaced messages stay readable and searchable,
/// and one summary takes their place for the model.
final class Compactor {
  Compactor(this._kernel);

  static const int _maxPerTurn = 3;

  final Kernel _kernel;

  /// Models t

### Bash
 :: cd /home/user/flutterclaw/packages/fc_runtime; cat lib/src/engine/system_prompt.dart lib/src/engine/user_message.dart; sed -n 1,95p lib/src/engine/summary_text.dart; cat lib/src/engine/side_call.dart; grep -n "void compact\|int compact\|compact(" -B8 -A50 lib/src/store/message_store.dart | sed -n 1,90p
-> import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fc_llm/fc_llm.dart';

import '../api/agent.dart';
import '../api/principal.dart';
import '../api/session.dart';
import '../kernel/kernel.dart';
import 'local_time.dart';
import 'texts.dart';

/// The system prompt and tools of a session, as they stay until it is compacted
/// or the user changes the agent.
final class FrozenPrompt {
  const FrozenPrompt({
    required this.system,
    required this.tools,
    required this.toolNames,
  });

  final SystemPrompt system;
  final List<ToolSpec> tools;
  final Set<String> toolNames;
}

/// Digest of a text, to notice that it changed.
String digestOf(String text) => sha256.convert(utf8.encode(text)).toString();

/// Whose eyes the conversation is for. A group stays a group when its owner
/// writes in it: what they may see must not end up where others read.
Principal

### Bash
 :: cd /home/user/flutterclaw/packages/fc_runtime; python3 - <<'EOF'
p='lib/src/engine/compaction_plan.dart'
s=open(p).read()
s=s.replace("""/// A call is never separated from its results, nor a piece of an answer from the
/// rest. [round] counts the attempts for
/// one request: each keeps half of what the one before kept.
""","""/// A call is never separated from its results, nor a piece of an answer from the
/// rest. [round] counts the attempts for one request: each keeps half of what
/// the one before kept.
""")
open(p,'w').write(s)
EOF
cd test/engine; cat > prompt_test.dart <<'EOF'
import 'support/engine.dart';

const Principal _group = Principal(
  id: 'telegram:-9',
  surface: Surf
-> Analyzing engine, store, engine, store...

  error - test/engine/compaction_test.dart:276:41 - There's no constant named 'chat' in 'LlmPurpose'. Try correcting the name to the name of an existing constant, or defining a constant named 'chat'. - undefined_enum_constant

1 issue found.
  Failed to load "test/engine/compaction_test.dart":
  test/engine/compaction_test.dart:276:41: Error: Member not found: 'chat'.
        if (request.purpose != LlmPurpose.chat) continue;
                                          ^^^^
00:01 +23 -1: Some tests failed.

Failing tests:
  test/engine/compaction_test.dart: loading test/engine/compaction_test.dart

Failing tests:
  test/engine/compaction_test.dart: loading test/engine/compaction_test.dart

### Bash
 :: cd /home/user/flutterclaw/packages/fc_runtime; grep -rn "enum LlmPurpose" -A12 ../fc_llm/lib/src | head -14;  sed -i 's/if (request.purpose != LlmPurpose.chat) continue;/if (request.purpose == LlmPurpose.compaction) continue;/' test/engine/compaction_test.dart; N=160 /tmp/claude-0/s/995877524076/scratchpad/engine/r.sh test/engine/compaction_test.dart
-> ../fc_llm/lib/src/model/request.dart:55:enum LlmPurpose {
../fc_llm/lib/src/model/request.dart-56-  turn,
../fc_llm/lib/src/model/request.dart-57-  compaction,
../fc_llm/lib/src/model/request.dart-58-  title,
../fc_llm/lib/src/model/request.dart-59-  memoryReview,
../fc_llm/lib/src/model/request.dart-60-  approvalReview,
../fc_llm/lib/src/model/request.dart-61-  extraction,
../fc_llm/lib/src/model/request.dart-62-}
../fc_llm/lib/src/model/request.dart-63-
../fc_llm/lib/src/model/request.dart-64-@immutable
../fc_llm/lib/src/model/request.dart-65-final class ToolSpec {
../fc_llm/lib/src/model/request.dart-66-  const ToolSpec({
../fc_llm/lib/src/model/request.dart-67-    required this.name,
Analyzing engine, store, engine, store...
No issues found!
00:00 +0: a long conversation is summarised in place, and nothing is lost
00:00 +1: the prompt is frozen again after it, and then stays
00:00 +2

### Bash
 :: cd /home/user/flutterclaw/packages/fc_runtime; python3 - <<'EOF'
p='test/engine/compaction_test.dart'
s=open(p).read()
s=s.replace("""/// Answers requests for a summary""","""/// Counts tokens the way a provider would, roughly.
LlmUsage _usageOf(LlmRequest request) => LlmUsage(
  input:
      (request.system.stable.length +
          request.system.context.length +
          messagesOf(request).join().length) ~/
      4,
  output: 5,
  calls: 1,
);

/// Answers requests for a summary""",1)
s=s.replace("""    : (chat ?? FakeLlm.say('ok'))(request);
""","""    : (chat ?? FakeLlm.say('ok', usage: _usageOf(request)))(request);
""")
s=s.replace("""              ? FakeLlm.callTool('read', {'n'
-> Analyzing engine, store, engine, store...
No issues found!
00:02 +11 -1: two hundred messages and many turns keep a valid history [E]
  Expected: be in range from 1 (inclusive) to 6 (inclusive)
    Actual: <0>
  
  package:matcher                         expect
  test/engine/compaction_test.dart 324:5  main.<fn>
  
00:02 +15 -1: Some tests failed.

Failing tests:
  test/engine/compaction_test.dart: two hundred messages and many turns keep a valid history

Consider enabling the flag chain-stack-traces to receive more detailed exceptions.
For example, 'dart test --chain-stack-traces'.

Consider enabling the flag chain-stack-traces to receive more detailed exceptions.
For example, 'dart test --chain-stack-traces'.

### Bash
 :: cd /home/user/flutterclaw/packages/fc_runtime; sed -i 's/_small(window: 64000)/_small(window: 40000)/' test/engine/compaction_test.dart; cd test/engine; cat > sessions_test.dart <<'EOF'
import 'dart:async';

import 'support/engine.dart';

Matcher _refused(RefusalReason reason) => throwsA(
  isA<RuntimeRefusal>().having((r) => r.reason, 'reason', reason),
);

void main() {
  late TestEngine engine;
  setUp(() => engine = TestEngine());

  var requests = 0;
  Future<MutationReceipt> change(
    String sessionId,
    SessionChange change, {
    String? requestId,
    int? revision,
    int? generation,
    Principal by = Principal.owner,
  }) => engine.sessions.mutate(
    SessionMutation(

-> Analyzing engine, store, engine, store...

  error - test/engine/sessions_test.dart:147:23 - 1 positional argument expected by 'RewindSession.new', but 0 found. Try adding the missing argument. - not_enough_positional_arguments
  error - test/engine/sessions_test.dart:147:23 - The named parameter 'messageId' isn't defined. Try correcting the name to an existing named parameter's name, or defining a named parameter with the name 'messageId'. - undefined_named_parameter
  error - test/engine/sessions_test.dart:193:21 - 1 positional argument expected by 'RewindSession.new', but 0 found. Try adding the missing argument. - not_enough_positional_arguments
  error - test/engine/sessions_test.dart:193:21 - The named parameter 'messageId' isn't defined. Try correcting the name to an existing named parameter's name, or defining a named parameter with the name 'messageId'. - undefined_named_paramet

### say
Subagent and compaction tests pass; fix the constructor calls.

### Bash
 :: cd /home/user/flutterclaw/packages/fc_runtime; sed -i 's/RewindSession(messageId: /RewindSession(/; s/ChangeModel(model: /ChangeModel(/; s/ChangeWorkspace(path: /ChangeWorkspace(/' test/engine/sessions_test.dart; sed -i "/^import 'dart:async';$/,+1d" test/engine/subagents_test.dart; head -5 test/engine/subagents_test.dart; N=200 /tmp/claude-0/s/995877524076/scratchpad/engine/r.sh test/engine/sessions_test.dart  | grep -v "^00.*[a-z]$"
-> import 'package:fc_runtime/src/kernel/ports.dart';

import 'support/engine.dart';

const Principal _ana = Principal(
Analyzing engine, store, engine, store...
No issues found!
00:00 +23: All tests passed!
00:00 +23: All tests passed!

### Bash
 :: cd /home/user/flutterclaw; grep -n -i "mode\|saver\|two sessions\|below\|critical" docs/architecture/energy.md | head -40; grep -rn "energy.mode" packages/fc_runtime/lib | head; cat packages/fc_runtime/lib/src/api/runtime.dart | sed -n 48,75p; ls packages/fc_runtime/lib/src/services/* | head -80
-> 7:## Availability modes
9:| Mode | Android | iOS | Who it is for |
29:| Saver | Battery saver, or below 20 % | Two sessions, no haptics on streaming, no blur, longer reconnect waits, no maintenance |
30:| Paused | Below 5 %, or overheating | Running turns finish or stop, nothing new starts by itself |
47:   the system asks to reduce motion, and on battery saver.

enum RuntimePhase {
  starting,
  ready,

  /// Finishing the running turns; new prompts are stored but not started.
  draining,
  stopped,
}

/// The agent runtime of this phone, and the only code that writes its data.
///
/// The gateways, the channels and, through them, the app all talk to this
/// interface. It lives in one isolate together with them, so reads are
/// synchronous and see a consistent state: nothing can change between reading a
/// snapshot and subscribing to the events that follow it.
///
/// Writes return a

### Bash
 :: cd /home/user/flutterclaw/packages/fc_runtime/lib/src; grep -rn "unknown\|interrupted" services/cron/*.dart | head -20; grep -n "energy" -r services/config | head; grep -n "energy" -B3 -A12 ../../../../docs/architecture/runtime.md | tail -20; grep -rn "TurnHost\|engine/" services tools --include=*.dart | head; cat services/cron/cron_run_watch.dart | head -120
-> services/cron/cron_outcome.dart:63:          ? 'Paused, because it was interrupted and has no other date.'
services/cron/cron_run_watch.dart:31:    TurnStatus.interrupted => const CronResult(
services/cron/cron_run_watch.dart:32:      interrupted,
services/cron/cron_run_watch.dart:45:  static const String interrupted = 'interrupted';
services/cron/cron_run_watch.dart:64:  /// `ok`, `silent`, `error`, `interrupted` or `missed`.
services/cron/cron_run_watch.dart:110:            CronResult.interrupted,
services/cron/cron_run_watch.dart:151:        CronResult.interrupted,
services/cron/cron_run_watch.dart:156:      Admission(status: AdmissionStatus.unknown) => const CronResult(
services/cron/cron_run_watch.dart:157:        CronResult.interrupted,
services/cron/cron_run_watch.dart:170:        CronResult.interrupted,
services/cron/local_cron.dart:323:    // While closing, every turn is interru

### Bash
 :: cd /home/user/flutterclaw/packages/fc_runtime/lib/src; cat services/cron/cron_outcome.dart | head -120; sed -n 95,150p services/config/config_schema.dart; ls tools/agent tools/pipeline; grep -rn "kernel.subagents\|kernel.gate\|kernel.prompts\|kernel.interactions" tools services | head -20
-> import '../../api/cron.dart';
import 'cron_run_watch.dart';

/// Failures in a row after which a job is paused.
const int maxCronFailures = 5;

/// Waiting times after the first, second and third failure in a row. After
/// that the job waits for its next regular time.
const List<Duration> cronRetryDelays = [
  Duration(minutes: 1),
  Duration(minutes: 5),
  Duration(minutes: 30),
];

/// What the end of a run means for its job. [streak] counts failures in a row
/// before this run.
///
/// [CronJob.nextRunAt] of [job] is the next regular time, which was stored when
/// the run began.
({CronJob job, int streak, String? pauseReason}) settleJob(
  CronJob job,
  CronRun run,
  CronResult result, {
  required int streak,
  required DateTime now,
}) {
  final summary = job.copyWith(
    lastRunAt: run.startedAt ?? run.scheduledFor,
    lastStatus: result.status,
    lastError: result.error,

### Bash
 :: cd /home/user/flutterclaw/packages/fc_runtime/lib/src; cat tools/pipeline/loop_guard.dart; sed -n 40,200p tools/pipeline/tool_executor.dart; sed -n 368,395p services/config/config_schema.dart; grep -rn "LoopGuard\|loop_guard" --include=*.dart . | grep -v "^./engine\|^./tools/pipeline/loop_guard"; grep -rn "setting" tools/pipeline/*.dart | head
-> import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';

import '../../api/tool.dart';

/// Notices when a model repeats itself without getting anywhere.
///
/// Counts are per turn: a new prompt is a reason to look again. They also start
/// over when a call changed something, because then the same question can have
/// another answer.
final class LoopGuard {
  static const int warnAt = 2;
  static const int refuseAt = 5;
  static const int warnAtFailures = 3;
  static const int stopAtFailures = 8;
  static const int _maxCycle = 4;
  static const int _laps = 3;

  /// Expensive tools and how often one turn may use them.
  static const Map<String, int> _limits = {
    'web_search': 50,
    'delegate_task': 50,
  };

  String? _turnId;
  final Map<String, ({String result, int count})> _repeats = {};
  final Map<String, int> _failures = {};
  fin

### Bash
 :: cd /home/user/flutterclaw/packages/fc_runtime; grep -n "markToolStarted" -A28 lib/src/store/admission_store.dart; python3 - <<'EOF'
import re
p='lib/src/engine/tool_round.dart'
s=open(p).read()
s=s.replace("import 'loop_guard.dart';\n","").replace("  final LoopGuard _guard = LoopGuard();\n","")
a=s.index("    final signature = LoopGuard.signatureOf")
b=s.index("    final hasEffects = _hasEffects(match);")
s=s[:a]+s[b:]
s=s.replace("""    final ToolResult result;
    try {
      // The race ends the wait even if the tool does not notice the
      // cancellation. The tool gets the same token.
      result = await token.race(""","""    try {
      // The race ends the wait even if the tool
-> 347:  void markToolStarted(
348-    String id, {
349-    required String callId,
350-    required String toolName,
351-    required bool hasEffects,
352-    required DateTime now,
353-  }) => _db.run(
354-    'INSERT OR REPLACE INTO tool_starts '
355-    '(admission_id, call_id, tool_name, has_effects, started_at) '
356-    'VALUES (?, ?, ?, ?, ?)',
357-    [id, callId, toolName, if (hasEffects) 1 else 0, now.epochSeconds],
358-  );
359-
360-  /// Forgets a call, in the transaction that stores its result.
361-  void markToolFinished(String id, String callId) => _db.run(
362-    'DELETE FROM tool_starts WHERE admission_id = ? AND call_id = ?',
363-    [id, callId],
364-  );
365-
366-  /// Calls that began in the turn of [id] and have no stored result.
367-  List<StartedCall> unfinishedCalls(String id) => [
368-    for (final row in _db.select(
369-      'SELECT * FROM tool_starts WHERE ad

### Bash
 :: cd /home/user/flutterclaw/packages/fc_runtime; rm lib/src/engine/loop_guard.dart; grep -rn "ToolNote.callLimit\|appClosed" lib/src/engine | grep -v texts.dart; python3 - <<'EOF'
p='lib/src/engine/texts.dart'
s=open(p).read()
a=s.index("  static String repeatWarning(")
b=s.index("/// First words of a summary for the mod")
s=s[:a].rstrip()+"\n}\n\n"+s[b:]
open(p,'w').write(s)
p='lib/src/engine/recovery.dart'
s=open(p).read()
s=s.replace("""      if (session.source == SessionSource.subagent) {
        // Nobody looks into the session of a subagent. The agent it works for
        // hears about it and decides.
        end(orphan, isExplained: true);
""","""      if (session.source == Session
-> Analyzing engine, store, engine, store...
No issues found!
00:06 +45 -1: test/engine/snapshot_test.dart: a client that joins at any time sees what the others see [E]
  TimeoutException after 0:00:05.000000: Test timed out after 5 seconds.
  dart:isolate  _RawReceivePort._handleMessage
  
00:12 +97 -2: test/engine/stop_test.dart: Stop at any event leaves a history a model accepts [E]
  TimeoutException after 0:00:05.000000: Test timed out after 5 seconds.
  dart:isolate  _RawReceivePort._handleMessage
  
00:12 +98 -2: test/engine/stop_test.dart: Stop at any event leaves a history a model accepts [E]
  Bad state: This database has already been closed
  package:sqlite3/src/implementation/database.dart 74:7    DatabaseImplementation.ensureOpen
  package:sqlite3/src/implementation/database.dart 379:5   DatabaseImplementation._prepareInternal
  package:sqlite3/src/implementation/database.dart

### Bash
 :: uptime; sed -i 's/--timeout 5s/--timeout 20s/' /tmp/claude-0/s/995877524076/scratchpad/engine/t.sh; N=100 /tmp/claude-0/s/995877524076/scratchpad/engine/r.sh test/engine test/store | grep -v "^00.*[a-z]$"
-> 01:07:10 up  2:17,  0 user,  load average: 13.05, 9.75, 6.73
Analyzing engine, store, engine, store...
No issues found!
00:13 +190: All tests passed!
00:13 +190: All tests passed!

### Bash
 :: cd /home/user/flutterclaw/packages/fc_runtime; grep -n "  [A-Za-z].*(\|^final class" lib/src/store/subagent_store.dart lib/src/store/admission_store.dart | grep -v "=>\|return\|_db" | head -70; cat > test/store/turn_state_test.dart <<'EOF'
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/store/admission_store.dart';
import 'package:fc_runtime/src/store/message_store.dart';
import 'package:fc_runtime/src/store/state_store.dart';
import 'package:fc_runtime/src/store/subagent_store.dart';
import 'package:test/test.dart';

final DateTime _t0 = DateTime.utc(2027, 1, 4, 9);

const Principal _ana = Principal(
  id: 'telegram:7',
  
-> lib/src/store/subagent_store.dart:12:final class SubagentRow {
lib/src/store/subagent_store.dart:13:  const SubagentRow({
lib/src/store/subagent_store.dart:56:final class SubagentStore {
lib/src/store/subagent_store.dart:69:      canonicalJson(principalToJson(row.parentPrincipal)),
lib/src/store/subagent_store.dart:70:      switch (row.deliver) {
lib/src/store/subagent_store.dart:87:  SubagentRow? _one(String sql, String arg) {
lib/src/store/subagent_store.dart:122:    id: row.str('id'),
lib/src/store/subagent_store.dart:123:    parentSessionId: row.str('parent_session_id'),
lib/src/store/subagent_store.dart:124:    parentTurnId: row.strOrNull('parent_turn_id'),
lib/src/store/subagent_store.dart:125:    parentPrincipal: principalFromJson(
lib/src/store/subagent_store.dart:126:      tryDecodeJsonObject(row.str('parent_principal'))!,
lib/src/store/subagent_store.dart:128:    deliver: switc

### Bash
 :: cd /home/user/flutterclaw/packages/fc_runtime; python3 - <<'EOF'
p='test/store/turn_state_test.dart'
s=open(p).read()
s=s.replace("""    // A repeated submission still finds its prompt under the old session.
    expect(admit('a', 'p2').wasDuplicate, isTrue);
""","""    // A repeated submission finds its prompt where it is now.
    expect(admit('b', 'p2').wasDuplicate, isTrue);
""")
s=s.replace("""    NewSession(requestId: id, parentId: parentId),
""","""    NewSession(
      requestId: id,
      parentId: parentId,
      source: parentId == null ? SessionSource.app : SessionSource.subagent,
    ),
""")
open(p,'w').write(s)
EOF
N=150 /tmp/claude-0/s/995877524076/scratchpad/engine/r.sh tes
-> Analyzing engine, store, engine, store...
No issues found!
00:03 +47: All tests passed!
00:03 +47: All tests passed!
   Woah! You appear to be trying to run flutter as root.
   We strongly recommend running the flutter tool without superuser privileges.
  /
📎
Analyzing fc_runtime...
No issues found!

### Bash
 :: cd /home/user/flutterclaw/packages/fc_runtime; python3 - <<'EOF'
p='lib/src/engine/turn_runner.dart'
s=open(p).read()
s=s.replace("""      await _compactor.beforeCall(turn);
""","""      await _compactor.beforeCall(turn);
      turn.readNotes(); // Making room can take a while.
""")
open(p,'w').write(s)
p='lib/src/engine/scheduler.dart'
s=open(p).read()
s=s.replace("""      final end = _kernel.events.turnOf(turn.admissionId);
""","""      final end = _kernel.events.turnOf(turn.admissionId)..ignore();
""")
open(p,'w').write(s)
p='test/engine/stop_test.dart'
s=open(p).read()
s=s.replace("""    test('at any event leaves a history""","""    test('ends the pause before a retry', () async {
  
-> Analyzing engine, store, engine, store...
No issues found!
00:06 +160: All tests passed!
00:06 +160: All tests passed!
   348 lib/src/engine/prompts.dart
   353 lib/src/engine/feed.dart
   365 lib/src/engine/interactions.dart
   372 lib/src/engine/subagents.dart
   391 lib/src/engine/session_mutations.dart
   393 lib/src/engine/model_step.dart
   397 lib/src/engine/scheduler.dart
  6814 total

### Bash
 :: cd /home/user/flutterclaw/packages/fc_runtime/lib/src; grep -rn "implements [A-Za-z, ]*\(ToolBox\|PromptSources\|AgentService\|ModelService\|ConfigService\|DeliveryLedger\|ToolService\|MediaService\|FileService\|UsageService\|KeyValueStore\|MemoryService\|SkillService\|CronService\|CommandService\|McpService\)" . | head -30; ls mcp tools/*; ls ../../test/tools ../../test/services
-> ./services/skills/local_skills.dart:29:final class LocalSkills implements SkillService, SkillEditor {
./services/agents/local_agents.dart:26:final class LocalAgents implements AgentService {
./services/config/local_config.dart:26:final class LocalConfig implements ConfigService {
./services/delivery/local_deliveries.dart:21:final class LocalDeliveries implements DeliveryLedger {
./services/cron/local_cron.dart:28:final class LocalCron implements CronService {
./services/media/local_media.dart:19:final class LocalMedia implements MediaService {
./services/files/local_storage.dart:6:final class LocalStorage implements KeyValueStore {
./services/files/local_files.dart:17:final class LocalFiles implements FileService {
./services/files/local_usage.dart:7:final class LocalUsage implements UsageService {
./services/models/local_models.dart:25:    implements ModelService, ProviderDirectory, Cre

### say
The engine and store tests are green. Next are the final checks: em dashes in comments, formatting, a larger seed run of the snapshot property, and leftovers from the loop guard I removed.

### Bash
 :: export PATH=/home/user/sdk/flutter/bin:$PATH ANDROID_HOME=/home/user/sdk/android; cd /home/user/flutterclaw/packages/fc_runtime
echo "--- em dashes in comments"; grep -n "^\s*//.*—" -r lib/src/engine lib/src/store test/engine test/store
echo "--- leftovers"; grep -rn "loop_guard\|LoopGuard\|repeatWarning\|repeatRefused\|TODO\|print(" lib/src/engine test/engine test/store | head
echo "--- callLimit users"; grep -rn "ToolNote\.\(callLimit\)" lib/src/engine | head
echo "--- format"; dart format --output=none --set-exit-if-changed lib/src/engine lib/src/store test/engine test/store 2>&1 | tail -3
echo "--- diff snapshot vs backup"; diff test/engine/snapshot_test.dart /tmp/claude-0/s/99587752
-> --- em dashes in comments
--- leftovers
--- callLimit users
--- format
  /
📎
Formatted 57 files (0 changed) in 0.39 seconds.
--- diff snapshot vs backup
same
30:    for (var seed = 0; seed < 60; seed++) {
31:      await _run(Random(seed), seed);
36:Future<void> _run(Random random, int seed) async {
50:    seed: seed,
101:      expect('$view', '${views.first}', reason: 'seed $seed');
106:      reason: 'seed $seed, a newcomer',
export PATH=/home/user/sdk/flutter/bin:$PATH ANDROID_HOME=/home/user/sdk/android
cd /home/user/flutterclaw/packages/fc_runtime
dart format lib/src/engine lib/src/store test/engine test/store >/dev/null 2>&1
dart analyze lib/src/engine lib/src/store test/engine test/store 2>&1 | sed -n '/Analyzing/,$p'
timeout -s KILL 120 dart test -j 4 --timeout 100s "$@" 2>&1 | sed -n '/00:0/,$p' | grep -v "^00:.*: loading" 
 M packages/fc_runtime/lib/src/api/channel.dart
 M packag

### Bash
 :: cd /home/user/flutterclaw/packages/fc_runtime; sed -n 60,215p /home/user/flutterclaw/docs/architecture/runtime.md; ls lib lib/src lib/src/engine
-> Prompts of one session run in order. Up to three sessions run at the same time,
two on battery saver.

One state machine runs every turn, for every surface:

1. Store the user message, with the per-turn facts for the model kept apart from
   the text the user wrote.
2. Read notes the user sent meanwhile (steering). Compact when the last call used
   more than half of the context window, three quarters below 512K.
3. Call the model. Retries and fallbacks belong to `fc_llm`; once text was shown
   it is never taken back.
4. Store the answer **before** running the tools it asks for. If that fails,
   nothing runs.
5. Run the tools, up to three at a time when they cannot disturb each other, and
   store each result as it arrives. Results keep the order of the calls.
6. Go to 2 until the model stops asking for tools.

| Situation | Behavior |
|---|---|
| Arguments are not valid JSON | Ask aga

### Bash
 :: cd /home/user/flutterclaw; git diff --stat packages/fc_runtime; git diff packages/fc_runtime/lib/src/api/channel.dart packages/fc_runtime/lib/src/store/ledger_store.dart | head -80; echo ---; grep -rn "guard\|identical\|same result" packages/fc_runtime/test/tools/pipeline -il; T=/root/.claude/projects/-home-user-flutterclaw/7702cfc4-28ce-5fc2-8ebf-1e2dd7823508/subagents/workflows/wf_00c9d3c8-5cf/agent-ae30efc3a39ca6d85.jsonl; echo "mentions in my transcript:"; grep -c "ledger_store.dart" $T; grep -c "api/channel.dart" $T
-> packages/fc_runtime/lib/src/api/channel.dart       |  12 +-
 .../fc_runtime/lib/src/store/admission_store.dart  | 198 +++++++++++++++++++--
 packages/fc_runtime/lib/src/store/codec.dart       |  18 ++
 .../fc_runtime/lib/src/store/ledger_store.dart     |  60 ++++++-
 .../fc_runtime/lib/src/store/message_store.dart    |  42 ++++-
 packages/fc_runtime/lib/src/store/schema.dart      |  37 +++-
 .../fc_runtime/lib/src/store/session_store.dart    |  63 +++++--
 packages/fc_runtime/lib/src/store/state_store.dart |   3 +
 8 files changed, 393 insertions(+), 40 deletions(-)
diff --git a/packages/fc_runtime/lib/src/api/channel.dart b/packages/fc_runtime/lib/src/api/channel.dart
index e3a79ee..df235a0 100644
--- a/packages/fc_runtime/lib/src/api/channel.dart
+++ b/packages/fc_runtime/lib/src/api/channel.dart
@@ -106,22 +106,32 @@ final class Delivery {
   final DateTime updatedAt;
 }
 
-/// Someb

### Bash
 :: export PATH=/home/user/sdk/flutter/bin:$PATH ANDROID_HOME=/home/user/sdk/android; cd /home/user/flutterclaw/packages/fc_runtime
sed -e 's/for (var seed = 0; seed < 60; seed++) {/for (var seed = 10000; seed < 11500; seed++) {/' test/engine/snapshot_test.dart > test/engine/snapshot_long_test.dart
python3 - <<'EOF'
p='test/engine/snapshot_long_test.dart'
s=open(p).read()
s=s.replace("      await _run(Random(seed), seed);","      await _run(Random(seed), seed);\n      done++;",1).replace("    for (var seed = 10000;","    var done = 0;\n    for (var seed = 10000;",1)
i=s.index("      done++;\n    }")+len("      done++;\n    }")
s=s[:i]+"\n    // ignore: avoid_print\n    print('SEEDS DONE $don
-> chunk: 3,
      reasoning: random.nextBool() ? 'hm' : '',
    ),
  }(request);
};

void main() {
  test('a client that joins at any time sees what the others see', () async {
    var done = 0;
    for (var seed = 10000; seed < 11500; seed++) {
      await _run(Random(seed), seed);
      done++;
    }
    // ignore: avoid_print
    print('SEEDS DONE $done');
  });
}

Future<void> _run(Random random, int seed) async {
  late final TestEngine engine;
  FakeTool tool(String name, ToolRisk risk) => FakeTool(
Running build hooks...
00:00 +0: loading test/engine/snapshot_long_test.dart
00:00 +0: a client that joins at any time sees what the others see
SEEDS DONE 1500
00:43 +1: All tests passed!

real	0m45.863s
user	0m43.405s
sys	0m1.454s
compaction_test.dart
crash_test.dart
interactions_test.dart
prompt_test.dart
queue_test.dart
sessions_test.dart
snapshot_test.dart
stop_test.dart
subagen

### say
You've hit your 5-hour limit · resets 3:50am (UTC)
