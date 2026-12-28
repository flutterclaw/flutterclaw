import '../../auth/client_record.dart';
import '../../context.dart';
import '../../server/request.dart';
import '../../server/route_table.dart';
import 'chat_upload_routes.dart';
import 'config_routes.dart';
import 'credential_routes.dart';
import 'cron_routes.dart';
import 'files_routes.dart';
import 'fs_routes.dart';
import 'mcp_routes.dart';
import 'memory_routes.dart';
import 'messaging_routes.dart';
import 'model_routes.dart';
import 'profile_routes.dart';
import 'rest_context.dart';
import 'session_list_routes.dart';
import 'session_routes.dart';
import 'skill_routes.dart';
import 'status_routes.dart';
import 'system_routes.dart';
import 'tool_routes.dart';
import 'usage_routes.dart';

/// Registers the REST surface of a Hermes gateway, apart from signing in.
void addHermesRestRoutes(
  GatewayContext context, {
  required RouteTable public,
  required RouteTable private,
  required Caller Function(GatewayRequest request) callerOf,
}) {
  final rest = RestContext(
    context,
    public: public,
    private: private,
    callerOf: callerOf,
  );
  addStatusRoutes(rest);
  addSystemRoutes(rest);
  addConfigRoutes(rest);
  addModelRoutes(rest);
  addCredentialRoutes(rest);
  addProfileRoutes(rest);
  addCronRoutes(rest.veiled);
  addSkillRoutes(rest);
  addToolRoutes(rest);
  addMcpRoutes(rest);
  addMessagingRoutes(rest);
  addMemoryRoutes(rest);
  addUsageRoutes(rest);
  addFsRoutes(rest);
  addFilesRoutes(rest);
  addChatUploadRoutes(rest);
  addSessionListRoutes(rest.veiled);
  addSessionRoutes(rest.veiled);
}
