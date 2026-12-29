/// Rules that turn off in version 2 what turning off [tool] did in version 1.
///
/// They are keys for `approvals.tools`. One tool of version 2 often does what
/// several did before. Then only the actions are turned off that do the same,
/// where a rule can name all of them. Otherwise the tool is turned off as a whole:
/// a permission the user took away must not come back under another name.
List<String> successorsOf(String tool) => _successors[tool] ?? const [];

/// The tools of version 1 that have a successor.
Iterable<String> get toolsOfVersion1 => _successors.keys;

/// The rules that 2.0.0 wrote for [tool]. It turned off all of the tool that does
/// the same now, and it did not have every tool there is.
List<String> rulesOf200(String tool) => _in200[tool] ?? successorsOf(tool);

const Map<String, List<String>> _successors = {
  'read_file': ['read_file'],
  'list_dir': ['search_files'],
  'write_file': _writing,
  'append_file': _writing,
  'edit_file': ['patch'],
  'run_shell_command': _shell,
  'sandbox_exec': _shell,
  'web_search': ['web_search'],
  'web_image_search': ['web_search(kind=images)'],
  'web_fetch': ['web_extract'],
  'web_browse': ['web_extract', '*browser*'],
  'http_request': ['http_request', 'web_download'],
  'image_generate': ['image_generate'],
  'tts': ['text_to_speech', 'media(action=speak)'],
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
  'cron_list': [
    'cronjob_manage(action=list)',
    'cronjob_manage(action=runs)',
    'cronjob_manage(action=look)',
  ],
  'cron_create': ['cronjob_manage(action=create)'],
  'cron_update': [
    'cronjob_manage(action=update)',
    'cronjob_manage(action=pause)',
    'cronjob_manage(action=resume)',
  ],
  'cron_delete': ['cronjob_manage(action=remove)'],
  'schedule_reminder': ['notify', '*reminder*', '*alarm*'],
  'cancel_reminder': ['notify(action=cancel)'],
  'skill_create': ['skill_manage'],
  'skill_install': ['skill_hub(action=install)'],
  'skill_remove': ['skill_manage(operations=*"action":"delete"*)'],
  'skill_search': ['skill_hub(action=search)'],
  'skill_list': ['skills_list'],
  'email_send': ['email(action=send)', 'compose'],
  'email_read': ['email(action=read)', 'email(action=search)'],
  'email_folders': ['email(action=folders)'],
  'mcp_server_list': ['mcp_manage(action=list)'],
  'mcp_server_add': ['mcp_manage(action=add)'],
  'mcp_server_remove': ['mcp_manage(action=remove)'],
  'ui_ask_user': ['clarify'],
  // A video is taken by the same action.
  'camera_take_photo': ['camera(action=take)', 'camera(action=snap)'],
  'camera_record_video': ['camera(video=true)'],
  'scan_qr': ['camera(action=scan)', 'camera(action=read_code)'],
  'pick_image_to_workspace': [
    'camera(action=pick)',
    'camera(action=photos)',
    'files_from_user',
  ],
  'pick_file_to_workspace': ['files_from_user'],
  'get_location': _location,
  'geofence_create': _location,
  // Steps and the like come from another tool than the rest.
  'get_health_data': ['health(action=summary)', 'activity'],
  'health_status': ['*health*', 'activity'],
  'contacts_search': ['contacts(action=search)', 'contacts(action=read)'],
  'contacts_create': ['contacts(action=create)'],
  'contacts_update': ['contacts(action=update)'],
  'calendar_list_events': [
    'calendar(action=events)',
    'calendar(action=calendars)',
  ],
  // Whoever may change an event can make another one of it.
  'calendar_create_event': [
    'calendar(action=create)',
    'calendar(action=update)',
    'calendar(action=delete)',
  ],
  'clipboard_read': ['clipboard(action=read)'],
  'clipboard_write': ['clipboard(action=write)'],
  'send_notification': ['notify'],
  'share_content': ['*share*', 'compose'],
  'media_control': [
    'media(action=pause)',
    'media(action=resume)',
    'media(action=next)',
    'media(action=previous)',
    'media(action=stop)',
    'media(action=seek)',
    'media(action=volume)',
  ],
  'media_play': ['media(action=play)', 'media(action=play_url)'],
  'run_shortcut': ['*shortcut*'],
  'device_status': ['phone_status'],
  'open_external_uri': ['open', 'compose'],
  'ui_launch_app': ['open', ..._screen],
  'ui_launch_intent': ['open', ..._screen],
  'ui_app_intents': ['open', ..._screen],
  'ui_list_apps': ['screen(action=apps)'],
  // A picture comes by itself where words say too little.
  'ui_screenshot': _screen,
  'ui_find_elements': _screen,
  'ui_tap': _screen,
  'ui_swipe': [
    'screen(action=swipe)',
    'screen(action=scroll)',
    'screen(action=drag)',
    'screen(steps=*"action":"swipe"*)',
    'screen(steps=*"action":"scroll"*)',
    'screen(steps=*"action":"drag"*)',
  ],
  'ui_click_element': _screen,
  'ui_type_text': [
    'screen(action=type)',
    'screen(action=type_secret)',
    'screen(steps=*"action":"type"*)',
  ],
  'ui_batch_actions': ['screen(action=do)'],
  'ui_global_action': [
    'screen(action=press)',
    'screen(steps=*"action":"press"*)',
  ],
};

const List<String> _writing = ['write_file', 'patch'];
const List<String> _shell = ['terminal', 'process'];
const List<String> _location = ['*location*'];
const List<String> _screen = ['*screen*'];

/// Where [rulesOf200] has something else than [successorsOf].
const Map<String, List<String>> _in200 = {
  'web_image_search': [],
  'http_request': ['http_request'],
  'tts': ['text_to_speech', ..._media],
  'cron_list': _routines,
  'cron_create': _routines,
  'cron_update': _routines,
  'cron_delete': _routines,
  'schedule_reminder': _reminders,
  'cancel_reminder': _reminders,
  'skill_install': _skills,
  'skill_remove': _skills,
  'skill_search': _skills,
  'email_send': ['compose'],
  'email_read': [],
  'email_folders': [],
  'mcp_server_list': [],
  'mcp_server_add': [],
  'mcp_server_remove': [],
  'camera_take_photo': _camera,
  'camera_record_video': _camera,
  'scan_qr': _camera,
  'pick_image_to_workspace': [..._camera, 'files_from_user'],
  'get_health_data': ['*health*', 'activity'],
  'contacts_search': _contacts,
  'contacts_create': _contacts,
  'contacts_update': _contacts,
  'calendar_list_events': _calendar,
  'calendar_create_event': _calendar,
  'clipboard_read': _clipboard,
  'clipboard_write': _clipboard,
  'send_notification': ['*notification*'],
  'media_control': _media,
  'media_play': _media,
  'ui_list_apps': _screen,
  'ui_swipe': _screen,
  'ui_type_text': _screen,
  'ui_batch_actions': _screen,
  'ui_global_action': _screen,
};

const List<String> _routines = ['cronjob_manage'];
const List<String> _reminders = [..._routines, '*reminder*', '*alarm*'];
const List<String> _skills = ['skill_manage'];
const List<String> _camera = ['*camera*'];
const List<String> _contacts = ['*contact*'];
const List<String> _calendar = ['*calendar*'];
const List<String> _clipboard = ['*clipboard*'];
const List<String> _media = ['*media*'];
