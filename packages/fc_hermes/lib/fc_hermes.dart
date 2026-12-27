/// A client for Hermes Agent: the connection to a server with its sessions,
/// the REST calls, signing in, and lending the phone to an agent.
///
/// Start with `HermesRemote` for a server on another machine, or with
/// `HermesConnection` and `HermesGateway` over a socket in memory for the
/// server on this phone.
library;

export 'src/api/api_client.dart';
export 'src/api/api_files.dart';
export 'src/api/api_jobs.dart';
export 'src/api/api_sessions.dart';
export 'src/api/api_settings.dart';
export 'src/api/api_values.dart';
export 'src/api/hermes_api.dart';
export 'src/auth/authenticated_transport.dart';
export 'src/auth/authenticator.dart';
export 'src/auth/credentials.dart';
export 'src/auth/loopback_sign_in.dart';
export 'src/auth/native_sign_in.dart';
export 'src/auth/server_probe.dart';
export 'src/auth/socket_dialer.dart';
export 'src/connection/client_identity.dart';
export 'src/connection/device_port.dart';
export 'src/connection/failure.dart';
export 'src/connection/hermes_connection.dart';
export 'src/connection/reconnect_policy.dart';
export 'src/connection/server_request.dart'
    show ServerRequest, ServerRequestOutcome;
export 'src/connection/state.dart';
export 'src/device_access/device_access_client.dart';
export 'src/device_access/device_capabilities.dart';
export 'src/device_access/device_data.dart';
export 'src/device_access/device_journal.dart';
export 'src/device_access/device_requests_api.dart';
export 'src/device_access/operations.dart';
export 'src/device_access/sharing.dart';
export 'src/device_bridge/device_bridge.dart';
export 'src/device_bridge/device_consent.dart';
export 'src/device_bridge/device_settings.dart';
export 'src/device_bridge/device_shell.dart';
export 'src/device_bridge/grant_book.dart' show DeviceShellGrant;
export 'src/hermes_remote.dart';
export 'src/http/gateway_address.dart';
export 'src/http/io_requester.dart';
export 'src/http/transport.dart';
export 'src/rpc/hermes_automations.dart';
export 'src/rpc/hermes_catalog.dart';
export 'src/rpc/hermes_gateway.dart';
export 'src/rpc/hermes_prompts.dart';
export 'src/rpc/hermes_sessions.dart';
export 'src/rpc/session_changes.dart';
export 'src/unsupported.dart';
export 'src/wire/events/event.dart';
export 'src/wire/frame.dart';
export 'src/wire/segment_assembler.dart';
export 'src/wire/server_info.dart';
export 'src/wire/session_cursor.dart';
export 'src/wire/values/admission.dart';
export 'src/wire/values/automation.dart';
export 'src/wire/values/capability.dart';
export 'src/wire/values/command.dart';
export 'src/wire/values/error_surface.dart';
export 'src/wire/values/message.dart';
export 'src/wire/values/model.dart';
export 'src/wire/values/profile.dart';
export 'src/wire/values/prompt_card.dart';
export 'src/wire/values/session.dart';
export 'src/wire/values/session_info.dart';
export 'src/wire/values/usage.dart';
