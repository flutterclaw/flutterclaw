import 'package:fc_core/fc_core.dart' show JsonMap, Phrases;

import '../api/tool.dart';
import '../kernel/kernel.dart';
import 'agent/agent_manage_tool.dart';
import 'agent/clarify_tool.dart';
import 'agent/cronjob_tool.dart';
import 'agent/delegate_task_tool.dart';
import 'agent/image_generate_tool.dart';
import 'agent/mcp_manage_tool.dart';
import 'agent/memory_tool.dart';
import 'agent/send_message_tool.dart';
import 'agent/session_search_tool.dart';
import 'agent/skill_hub_tool.dart';
import 'agent/skill_tools.dart';
import 'agent/text_to_speech_tool.dart';
import 'agent/todo_list_tool.dart';
import 'agent/vision_tool.dart';
import 'calculate/calculate_tool.dart';
import 'discovery/discovery_tools.dart';
import 'email/email_tool.dart';
import 'files/make_document_tool.dart';
import 'files/patch_tool.dart';
import 'files/read_file_tool.dart';
import 'files/search_files_tool.dart';
import 'files/write_file_tool.dart';
import 'net/home_hosts.dart';
import 'net/safe_http.dart';
import 'pipeline/result_shaper.dart';
import 'policy/session_state.dart';
import 'terminal/background_jobs.dart';
import 'terminal/job_watch.dart';
import 'terminal/process_tool.dart';
import 'terminal/terminal_tool.dart';
import 'web/http_request_tool.dart';
import 'web/web_download_tool.dart';
import 'web/web_extract_tool.dart';
import 'web/web_search_tool.dart';

/// The tools that come with the runtime.
List<Tool> builtInTools(
  Kernel kernel, {
  required ToolSessionStates states,
  required ResultShaper shaper,
  required SafeHttp http,
  required BackgroundJobs jobs,
  required JobWatch watch,
  required DeferredTools deferred,
  required ListedTools listed,
  required bool Function(Tool tool, JsonMap arguments, ToolContext context)
  mayLookAt,
  required Iterable<Tool> Function(String? agentId) toolsOf,
}) {
  final home = HomeHosts.of(kernel);
  return [
    ReadFileTool(kernel, states, shaper),
    WriteFileTool(kernel, states),
    PatchTool(kernel, states),
    MakeDocumentTool(),
    SearchFilesTool(shaper),
    CalculateTool(),
    WebSearchTool(kernel, http),
    WebExtractTool(kernel, http, shaper, home),
    HttpRequestTool(http, home),
    WebDownloadTool(kernel, http, home),
    MemoryTool(kernel),
    SessionSearchTool(kernel),
    SkillViewTool(kernel, states),
    SkillsListTool(kernel),
    SkillManageTool(kernel, states),
    SkillHubTool(kernel),
    ClarifyTool(kernel),
    TodoListTool(kernel),
    DelegateTaskTool(kernel, http),
    CronjobTool(kernel, toolsOf),
    AgentManageTool(kernel),
    McpManageTool(kernel, mayLookAt: mayLookAt),
    SendMessageTool(kernel),
    EmailTool(kernel),
    VisionTool(kernel, http),
    ImageGenerateTool(kernel, http),
    TextToSpeechTool(kernel),
    TerminalTool(kernel, jobs, watch, shaper),
    ProcessTool(kernel, jobs),
    ToolSearchTool(deferred, listed),
    ToolDescribeTool(deferred, listed),
    const ToolCallTool(),
  ];
}

/// The toolsets of the runtime and those the phone usually adds.
List<Toolset> knownToolsets(Phrases say) => [
  Toolset('files', say('Read, write and search the files of the workspace')),
  Toolset('web', say('Search the web, read pages and send HTTP requests')),
  Toolset('memory', say('Remember facts and search earlier chats')),
  Toolset('skills', say('Read and write instructions for certain tasks')),
  Toolset('planning', say('To-do lists, questions to you and helpers')),
  Toolset('terminal', say('Run commands in the Linux sandbox')),
  Toolset('automation', say('Reminders and routines')),
  Toolset('agents', say('Make, change and delete agents')),
  Toolset('services', say('Connect services that bring more tools')),
  Toolset('messaging', say('Send messages in the connected messengers')),
  Toolset('email', say('Read, sort and send your email')),
  Toolset('media', say('Look at pictures, make them and put words into sound')),
  Toolset('discovery', say('Find tools that are loaded when they are needed')),
];
