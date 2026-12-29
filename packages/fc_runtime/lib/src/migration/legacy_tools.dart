/// Rules that turn off in version 2 what turning off [tool] did in version 1.
///
/// They are tool names and patterns for `approvals.tools`. One tool of version 2
/// often does what several did before. It is then turned off as a whole: a
/// permission the user took away must not come back under another name.
List<String> successorsOf(String tool) => _successors[tool] ?? const [];

const Map<String, List<String>> _successors = {
  'read_file': ['read_file'],
  'list_dir': ['search_files'],
  'write_file': _writing,
  'append_file': _writing,
  'edit_file': ['patch'],
  'run_shell_command': _shell,
  'sandbox_exec': _shell,
  'web_search': ['web_search'],
  'web_image_search': ['web_search'],
  'web_fetch': ['web_extract'],
  'web_browse': ['web_extract', '*browser*'],
  'http_request': ['http_request', 'web_download'],
  'image_generate': ['image_generate'],
  'tts': ['text_to_speech', '*media*'],
  'pdf': ['pdf'],
  'memory_write': ['memory'],
  'memory_get': ['memory'],
  'memory_search': ['memory', 'session_search'],
  'message': ['send_message'],
  'sessions_send': ['send_message'],
  'sessions_spawn': ['delegate_task'],
  'subagents': ['delegate_task'],
  'agent_send': ['delegate_task'],
  'sessions_list': ['session_search'],
  'sessions_history': ['session_search'],
  'channel_sessions': ['session_search'],
  'cron_list': _routines,
  'cron_create': _routines,
  'cron_update': _routines,
  'cron_delete': _routines,
  'schedule_reminder': ['notify', '*reminder*', '*alarm*'],
  'cancel_reminder': ['notify', '*reminder*', '*alarm*'],
  'skill_create': ['skill_manage'],
  'skill_install': ['skill_hub'],
  'skill_remove': ['skill_manage'],
  'skill_search': ['skill_hub'],
  'skill_list': ['skills_list'],
  'email_send': ['email', 'compose'],
  'email_read': ['email'],
  'email_folders': ['email'],
  'mcp_server_list': ['mcp_manage'],
  'mcp_server_add': ['mcp_manage'],
  'mcp_server_remove': ['mcp_manage'],
  'ui_ask_user': ['clarify'],
  'camera_take_photo': _camera,
  'camera_record_video': _camera,
  'scan_qr': _camera,
  'pick_image_to_workspace': [..._camera, 'files_from_user'],
  'pick_file_to_workspace': ['files_from_user'],
  'get_location': _location,
  'geofence_create': _location,
  'get_health_data': _health,
  'health_status': _health,
  'contacts_search': _contacts,
  'contacts_create': _contacts,
  'contacts_update': _contacts,
  'calendar_list_events': _calendar,
  'calendar_create_event': _calendar,
  'clipboard_read': _clipboard,
  'clipboard_write': _clipboard,
  'send_notification': ['notify'],
  'share_content': ['*share*', 'compose'],
  'media_control': ['*media*'],
  'media_play': ['*media*'],
  'run_shortcut': ['*shortcut*'],
  'device_status': ['phone_status'],
  'open_external_uri': ['open', 'compose'],
  'ui_launch_app': ['open', ..._screen],
  'ui_launch_intent': ['open', ..._screen],
  'ui_app_intents': ['open', ..._screen],
  'ui_list_apps': _screen,
  'ui_screenshot': _screen,
  'ui_find_elements': _screen,
  'ui_tap': _screen,
  'ui_swipe': _screen,
  'ui_click_element': _screen,
  'ui_type_text': _screen,
  'ui_batch_actions': _screen,
  'ui_global_action': _screen,
};

const List<String> _writing = ['write_file', 'patch'];
const List<String> _shell = ['terminal', 'process'];
const List<String> _routines = ['cronjob_manage'];
const List<String> _camera = ['*camera*'];
const List<String> _location = ['*location*'];

/// Steps and the like come from another tool than the rest.
const List<String> _health = ['*health*', 'activity'];
const List<String> _contacts = ['*contact*'];
const List<String> _calendar = ['*calendar*'];
const List<String> _clipboard = ['*clipboard*'];
const List<String> _screen = ['*screen*'];
