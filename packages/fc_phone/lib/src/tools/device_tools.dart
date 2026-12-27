import 'camera/camera_tool.dart';
import 'device/activity_tool.dart';
import 'device/clipboard_tool.dart';
import 'device/location_tool.dart';
import 'device/status_tool.dart';
import 'everyday/alarm_tool.dart';
import 'everyday/compose_tool.dart';
import 'everyday/files_tool.dart';
import 'everyday/media_tool.dart';
import 'everyday/notifications_tool.dart';
import 'everyday/open_tool.dart';
import 'everyday/share_tool.dart';
import 'everyday/shortcut_tool.dart';
import 'everyday/signal_tool.dart';
import 'health/health_tool.dart';
import 'personal/calendar_tool.dart';
import 'personal/contacts_tool.dart';
import 'personal/reminders_tool.dart';
import 'phone_tool.dart';

/// The tools about the phone and what is on it. Every one decides by the phone
/// it is offered to whether it exists there.
List<PhoneTool> deviceTools() => const [
  CalendarTool(),
  RemindersTool(),
  ContactsTool(),
  HealthTool(),
  LocationTool(),
  ActivityTool(),
  CameraTool(),
  FilesFromUserTool(),
  PhoneStatusTool(),
  ClipboardTool(),
  ShareTool(),
  OpenTool(),
  ComposeTool(),
  AlarmTool(),
  NotificationsTool(),
  MediaTool(),
  SignalTool(),
  RunShortcutTool(),
];
