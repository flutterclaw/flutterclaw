/// The agent that lives on the phone.
///
/// See `docs/architecture/runtime.md`.
library;

export 'package:fc_mail/fc_mail.dart'
    show
        MailAccess,
        MailProblem,
        MailProvider,
        MailServer,
        isMailHost,
        providerAt,
        providerOf;

export 'src/api/agent.dart';
export 'src/api/catalog.dart';
export 'src/api/channel.dart';
export 'src/api/channel_fault.dart';
export 'src/api/channel_linking.dart';
export 'src/api/chat_reminder.dart';
export 'src/api/cron.dart';
export 'src/api/data.dart';
export 'src/api/energy.dart';
export 'src/api/event.dart';
export 'src/api/google_sign_in.dart';
export 'src/api/host.dart';
export 'src/api/interaction.dart';
export 'src/api/mail.dart';
export 'src/api/mcp_server.dart';
export 'src/api/message_change.dart';
export 'src/api/model_trouble.dart';
export 'src/api/principal.dart';
export 'src/api/prompt.dart';
export 'src/api/refusal.dart';
export 'src/api/runtime.dart';
export 'src/api/service_sign_in.dart';
export 'src/api/session.dart';
export 'src/api/shell_setup.dart';
export 'src/api/skill_fault.dart';
export 'src/api/stand_in.dart';
export 'src/api/terminal.dart';
export 'src/api/tool.dart';
export 'src/api/voice_call.dart';
export 'src/attachments/attachment_place.dart' show attachmentPlace;
export 'src/engine/compaction_plan.dart' show summaryPoint;
export 'src/engine/silence.dart' show SilenceRule, readSilence;
export 'src/engine/user_files.dart' show filesForUser;
export 'src/kernel/zones.dart' show findZone, wallClock;
export 'src/local_runtime.dart' show LocalRuntime;
export 'src/mcp/connectors.dart';
export 'src/mcp/mcp_paste.dart';
export 'src/mcp/mcp_program_kind.dart';
export 'src/mcp/mcp_server_check.dart' show isHeader;
export 'src/mcp/mcp_settings.dart' show isVariableName;
export 'src/mcp/registered_app.dart';
export 'src/migration/migration_api.dart';
export 'src/services/commands/side_context.dart' show sideContext;
export 'src/services/config/config_schema.dart'
    show configSchema, configSchemaIn;
export 'src/services/config/schema_check.dart' show SchemaIssue, checkSchema;
export 'src/services/cron/cron_expression.dart';
export 'src/services/cron/schedule_text.dart' show parseScheduleText;
export 'src/services/cron/trigger_text.dart' show describeTrigger, shownPage;
export 'src/services/memory/memory_text.dart' show memorySize;
export 'src/services/models/consent.dart' show consentFor;
export 'src/services/shared/trash_notes.dart';
export 'src/store/copied_database.dart';
export 'src/store/state_db.dart' show isSoundDatabase;
export 'src/tools/files/workspace_files.dart' show formatBytes;
export 'src/tools/files/workspace_path.dart';
export 'src/tools/net/address_guard.dart';
export 'src/tools/net/home_hosts.dart';
export 'src/tools/net/host_kind.dart' show isAtHome;
export 'src/tools/net/safe_http.dart'
    show
        ConfiguredReach,
        PublicReach,
        Reach,
        SafeHttp,
        SafeHttpException,
        SafeHttpResponse;
export 'src/tools/net/shown_address.dart' show hasStars;
export 'src/tools/pipeline/untrusted.dart' show wrapUntrusted;
export 'src/tools/policy/tool_rules.dart' show ToolRules;
export 'src/tools/text_window.dart' show movedIn;
export 'src/tools/tool_failure.dart' show ToolFailure;
export 'src/tools/web/download.dart'
    show Download, downloadsFolder, saveDownload;
export 'src/tools/web/search_problem.dart';
export 'src/tools/web/web_region.dart' show regionOf;
export 'src/tools/web/web_search_tool.dart' show WebSecrets;
