/// What the screens of the app work with: machines, their agents, chats and
/// routines, whether they are on this phone, on a Hermes server or on an OpenClaw
/// server.
///
/// Start with `Fleet`. Nothing here knows Flutter.
library;

export 'src/api/agents.dart';
export 'src/api/asks.dart';
export 'src/api/chat.dart';
export 'src/api/chat_handle.dart';
export 'src/api/failure_sign.dart';
export 'src/api/files.dart';
export 'src/api/fleet.dart';
export 'src/api/live.dart';
export 'src/api/live_text.dart';
export 'src/api/machine.dart';
export 'src/api/models.dart';
export 'src/api/plain_line.dart';
export 'src/api/readable_error.dart';
export 'src/api/routine_triggers.dart';
export 'src/api/routines.dart';
export 'src/api/skills.dart';
export 'src/api/timeline.dart';
export 'src/api/trouble.dart';
export 'src/fleet/client_paths.dart';
export 'src/fleet/local_fleet.dart';
export 'src/hermes/hermes_machine.dart';
export 'src/openclaw/openclaw_machine.dart'
    show OpenClawMachine, openClawMachine;
export 'src/ports/key_store.dart';
export 'src/ports/loans.dart';
