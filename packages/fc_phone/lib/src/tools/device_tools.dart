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
import 'everyday/notify_tool.dart';
import 'everyday/open_tool.dart';
import 'everyday/share_tool.dart';
import 'everyday/shortcut_tool.dart';
import 'everyday/signal_tool.dart';
import 'health/health_tool.dart';
import 'personal/calendar_tool.dart';
import 'personal/contacts_tool.dart';
import 'personal/reminders_tool.dart';
import 'phone_tool.dart';
import 'web/sound_sources.dart';
import 'web/web_addresses.dart';

/// The tools about the phone and what is on it. Every one decides by the phone
/// it is offered to whether it exists there.
///
/// [addresses] decides what may be played from the web. [findSound] replaces the
/// requests that follow an address to its sound.
List<PhoneTool> deviceTools({
  WebAddresses? addresses,
  SoundFinder? findSound,
}) => [
  const CalendarTool(),
  const RemindersTool(),
  const ContactsTool(),
  const HealthTool(),
  const LocationTool(),
  const ActivityTool(),
  const CameraTool(),
  const FilesFromUserTool(),
  const PhoneStatusTool(),
  const ClipboardTool(),
  const ShareTool(),
  const OpenTool(),
  const ComposeTool(),
  const AlarmTool(),
  const NotificationsTool(),
  const NotifyTool(),
  MediaTool(addresses: addresses, find: findSound),
  const SignalTool(),
  const RunShortcutTool(),
];
