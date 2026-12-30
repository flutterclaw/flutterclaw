import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import '../api/catalog.dart';
import '../api/cron.dart';
import '../mcp/mcp_moved_routines.dart';
import 'new_home.dart';
import 'routine_sites.dart';

/// What the routines of version 1 may go on to do. It never asked about any tool,
/// and here nobody is there to ask while they run. So they get what the switches
/// on their page stand for, where the user sees it and can take it away.
///
/// What a rule of `approvals.tools` forbids stays so. Not in it are the operation
/// of other apps, where the user names each app here, scripts on web pages, which
/// could send anything anywhere, and what no routine may do, such as installing
/// skills. `version1_routines_test.dart` in fc_phone compares it with all tools.
final class RoutinePermissions {
  RoutinePermissions({required this._turnedOff, required this._services});

  /// Tools that others notice or that show something private, with those of
  /// version 1 that did the same.
  @visibleForTesting
  static const Map<String, List<String>> before = {
    'calendar': ['calendar_list_events', 'calendar_create_event'],
    'contacts': ['contacts_search', 'contacts_create', 'contacts_update'],
    'location': ['get_location'],
    'health': ['get_health_data'],
    'activity': ['get_health_data'],
    'clipboard': ['clipboard_read', 'clipboard_write'],
    'camera': [
      'camera_take_photo', 'camera_record_video', 'scan_qr', //
      'pick_image_to_workspace',
    ],
    'email': ['email_read', 'email_send', 'email_folders'],
    'http_request': ['http_request'],
    'send_message': ['message', 'sessions_send'],
    'media': ['media_play'],
    'open': [
      'open_external_uri', 'ui_launch_app', 'ui_launch_intent', //
      'ui_app_intents',
    ],
    'run_shortcut': ['run_shortcut'],
    'browser_act': ['web_browse'],
  };

  /// The tools of version 1 that were turned off.
  final Set<String> _turnedOff;

  /// The addresses of the MCP servers that version 1 could use, by their names
  /// now.
  final Map<String, Uri> _services;

  /// The routines that have got something, by their ids.
  final Set<String> routines = {};

  /// For [routine], which ran in version 1 or could have been turned on there.
  /// [sites] are those of [sitesOpenedBy].
  List<ApprovalRule> forRoutine(
    CronJob routine, {
    required Iterable<String> sites,
    required DateTime now,
  }) => [
    for (final MapEntry(key: tool, value: before)
        in RoutinePermissions.before.entries)
      if (!before.every(_turnedOff.contains))
        ApprovalRule.inRoutine(routine, tool, createdAt: now),
    for (final site in sites)
      ApprovalRule.forSite(routine, site, createdAt: now),
  ];

  /// Notes the services for [routines], under the keys of `state.db`: which tools
  /// a service has is not known before it is asked.
  /// With [isThere] only those that are still there.
  Map<String, String> notesFor(
    Iterable<String> routines, {
    bool Function(String name, Uri url)? isThere,
  }) => {
    for (final MapEntry(key: name, value: url) in _services.entries)
      if (routines.isNotEmpty && (isThere?.call(name, url) ?? true))
        'app.${McpMovedRoutines.keyOf(name)}': McpMovedRoutines.noteOf(
          url,
          routines,
        ),
  };

  /// Stores all of it for [jobs].
  void store(NewHome home, Iterable<CronJob> jobs, {required DateTime now}) {
    for (final job in jobs) {
      forRoutine(
        job,
        sites: sitesOpenedBy(job, home.db),
        now: now,
      ).forEach(home.rules.add);
      routines.add(job.id);
    }
    notesFor(routines).forEach(home.meta.write);
  }

  /// The addresses in [settings], which are those of `mcp_servers`. Programs are
  /// not among them: version 1 could not run any.
  static Map<String, Uri> servicesIn(JsonMap? settings) => {
    for (final MapEntry(:key, :value) in (settings ?? const {}).entries)
      if (Uri.tryParse(asJsonMap(value)?.str('url') ?? '') case final url?
          when url.host.isNotEmpty)
        key: url,
  };
}
