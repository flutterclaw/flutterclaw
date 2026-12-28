import 'package:fc_core/fc_core.dart';

import 'node_operation.dart';
import 'shapes/device_shapes.dart';
import 'shapes/media_shapes.dart';
import 'shapes/personal_shapes.dart';
import 'shapes/place_shapes.dart';
import 'shapes/run_shapes.dart';
import 'shapes/system_shapes.dart';

const _both = {NodePlatform.android, NodePlatform.ios};
const _android = {NodePlatform.android};
const _ios = {NodePlatform.ios};

/// Every command this client can offer, with its parameters and result.
///
/// Canvas commands are missing on purpose: the gateway has dropped them for
/// phones.
abstract final class NodeOperations {
  // Device.
  static const deviceInfo = NodeOperation<NoParams, DeviceInfo>(
    'device.info',
    cap: 'device',
    platforms: _both,
    decode: NoParams.fromJson,
    encode: _deviceInfo,
  );
  static const deviceStatus = NodeOperation<NoParams, DeviceStatus>(
    'device.status',
    cap: 'device',
    platforms: _both,
    decode: NoParams.fromJson,
    encode: _deviceStatus,
  );
  static const devicePermissions = NodeOperation<NoParams, DevicePermissions>(
    'device.permissions',
    cap: 'device',
    platforms: _android,
    decode: NoParams.fromJson,
    encode: _devicePermissions,
  );
  static const deviceHealth = NodeOperation<NoParams, DeviceHealth>(
    'device.health',
    cap: 'device',
    platforms: _android,
    decode: NoParams.fromJson,
    encode: _deviceHealth,
  );
  static const deviceApps = NodeOperation<AppsQuery, InstalledApps>(
    'device.apps',
    cap: 'device',
    platforms: _android,
    decode: AppsQuery.fromJson,
    encode: _deviceApps,
  );

  // Camera and screen.
  static const cameraList = NodeOperation<NoParams, CameraDevices>(
    'camera.list',
    cap: 'camera',
    platforms: _both,
    foregroundOn: _both,
    decode: NoParams.fromJson,
    encode: _cameraList,
  );
  static const cameraSnap = NodeOperation<CameraSnap, CameraPhoto>(
    'camera.snap',
    cap: 'camera',
    platforms: _both,
    foregroundOn: _both,
    needsAllowlist: true,
    decode: CameraSnap.fromJson,
    encode: _cameraSnap,
  );
  static const cameraClip = NodeOperation<CameraClip, CameraVideo>(
    'camera.clip',
    cap: 'camera',
    platforms: _both,
    foregroundOn: _both,
    needsAllowlist: true,
    decode: CameraClip.fromJson,
    encode: _cameraClip,
  );
  static const screenRecord = NodeOperation<ScreenRecording, ScreenVideo>(
    'screen.record',
    cap: 'screen',
    platforms: _ios,
    foregroundOn: _ios,
    needsAllowlist: true,
    decode: ScreenRecording.fromJson,
    encode: _screenRecord,
  );
  static const photosLatest = NodeOperation<PhotosQuery, LibraryPhotos>(
    'photos.latest',
    cap: 'photos',
    platforms: _both,
    decode: PhotosQuery.fromJson,
    encode: _photosLatest,
  );

  // Place and movement.
  static const locationGet = NodeOperation<LocationQuery, LocationFix>(
    'location.get',
    cap: 'location',
    platforms: _both,
    decode: LocationQuery.fromJson,
    encode: _locationGet,
  );
  static const motionActivity = NodeOperation<MotionRange, MotionActivities>(
    'motion.activity',
    cap: 'motion',
    platforms: _both,
    decode: MotionRange.fromJson,
    encode: _motionActivity,
  );
  static const motionPedometer = NodeOperation<MotionRange, PedometerReading>(
    'motion.pedometer',
    cap: 'motion',
    platforms: _both,
    decode: MotionRange.fromJson,
    encode: _motionPedometer,
  );

  // Personal data.
  static const contactsSearch = NodeOperation<ContactsQuery, List<Contact>>(
    'contacts.search',
    cap: 'contacts',
    platforms: _both,
    decode: ContactsQuery.fromJson,
    encode: contactsToJson,
  );
  static const contactsAdd = NodeOperation<NewContact, Contact>(
    'contacts.add',
    cap: 'contacts',
    platforms: _both,
    needsAllowlist: true,
    decode: NewContact.fromJson,
    encode: _contactsAdd,
  );
  static const calendarEvents =
      NodeOperation<CalendarQuery, List<CalendarEvent>>(
        'calendar.events',
        cap: 'calendar',
        platforms: _both,
        decode: CalendarQuery.fromJson,
        encode: eventsToJson,
      );
  static const calendarAdd = NodeOperation<NewCalendarEvent, CalendarEvent>(
    'calendar.add',
    cap: 'calendar',
    platforms: _both,
    needsAllowlist: true,
    decode: NewCalendarEvent.fromJson,
    encode: _calendarAdd,
  );
  static const remindersList = NodeOperation<RemindersQuery, List<Reminder>>(
    'reminders.list',
    cap: 'reminders',
    platforms: _ios,
    decode: RemindersQuery.fromJson,
    encode: remindersToJson,
  );
  static const remindersAdd = NodeOperation<NewReminder, Reminder>(
    'reminders.add',
    cap: 'reminders',
    platforms: _ios,
    needsAllowlist: true,
    decode: NewReminder.fromJson,
    encode: _remindersAdd,
  );

  // Messages and notifications.
  static const systemNotify = NodeOperation<NotifyRequest, void>(
    'system.notify',
    cap: 'system',
    platforms: _both,
    decode: NotifyRequest.fromJson,
    encode: _nothing,
  );
  static const notificationsList = NodeOperation<NoParams, PostedNotifications>(
    'notifications.list',
    cap: 'notifications',
    platforms: _android,
    decode: NoParams.fromJson,
    encode: _notificationsList,
  );
  static const notificationsActions =
      NodeOperation<NotificationAction, NotificationAction>(
        'notifications.actions',
        cap: 'notifications',
        platforms: _android,
        decode: NotificationAction.fromJson,
        encode: _notificationsActions,
      );
  static const smsSend = NodeOperation<SmsMessage, SmsMessage>(
    'sms.send',
    cap: 'sms',
    platforms: _android,
    needsAllowlist: true,
    decode: SmsMessage.fromJson,
    encode: _smsSend,
  );
  static const smsSearch = NodeOperation<SmsQuery, SmsRecords>(
    'sms.search',
    cap: 'sms',
    platforms: _android,
    needsAllowlist: true,
    decode: SmsQuery.fromJson,
    encode: _smsSearch,
  );

  // Commands in the phone's sandbox. No official phone app has them.
  static const systemRun = NodeOperation<RunRequest, RunResult>(
    'system.run',
    cap: 'system',
    platforms: {},
    needsAllowlist: true,
    decode: RunRequest.fromJson,
    encode: _systemRun,
  );

  /// What the gateway asks before every [systemRun] of an agent. Without it the
  /// agent cannot run anything.
  static const systemRunPrepare = NodeOperation<RunRequest, PreparedRun>(
    'system.run.prepare',
    cap: 'system',
    platforms: {},
    needsAllowlist: true,
    decode: RunRequest.fromJson,
    encode: _systemRunPrepare,
  );

  /// Returns the absolute path of every program found.
  static const systemWhich = NodeOperation<WhichQuery, Map<String, String>>(
    'system.which',
    cap: 'system',
    platforms: {},
    needsAllowlist: true,
    decode: WhichQuery.fromJson,
    encode: _systemWhich,
  );

  static const List<NodeOperation<Object?, Object?>> all = [
    deviceInfo,
    deviceStatus,
    devicePermissions,
    deviceHealth,
    deviceApps,
    cameraList,
    cameraSnap,
    cameraClip,
    screenRecord,
    photosLatest,
    locationGet,
    motionActivity,
    motionPedometer,
    contactsSearch,
    contactsAdd,
    calendarEvents,
    calendarAdd,
    remindersList,
    remindersAdd,
    systemNotify,
    notificationsList,
    notificationsActions,
    smsSend,
    smsSearch,
    systemRun,
    systemRunPrepare,
    systemWhich,
  ];
}

// Constant constructors take functions, not methods of a value.
JsonMap _deviceInfo(DeviceInfo r) => r.toJson();
JsonMap _deviceStatus(DeviceStatus r) => r.toJson();
JsonMap _devicePermissions(DevicePermissions r) => r.toJson();
JsonMap _deviceHealth(DeviceHealth r) => r.toJson();
JsonMap _deviceApps(InstalledApps r) => r.toJson();
JsonMap _cameraList(CameraDevices r) => r.toJson();
JsonMap _cameraSnap(CameraPhoto r) => r.toJson();
JsonMap _cameraClip(CameraVideo r) => r.toJson();
JsonMap _screenRecord(ScreenVideo r) => r.toJson();
JsonMap _photosLatest(LibraryPhotos r) => r.toJson();
JsonMap _locationGet(LocationFix r) => r.toJson();
JsonMap _motionActivity(MotionActivities r) => r.toJson();
JsonMap _motionPedometer(PedometerReading r) => r.toJson();
JsonMap _contactsAdd(Contact r) => {'contact': r.toJson()};
JsonMap _calendarAdd(CalendarEvent r) => {'event': r.toJson()};
JsonMap _remindersAdd(Reminder r) => {'reminder': r.toJson()};
JsonMap? _nothing(void _) => null;
JsonMap _notificationsList(PostedNotifications r) => r.toJson();
JsonMap _notificationsActions(NotificationAction r) => r.toResult();
JsonMap _smsSend(SmsMessage r) => r.toResult();
JsonMap _smsSearch(SmsRecords r) => r.toJson();
JsonMap _systemRun(RunResult r) => r.toJson();
JsonMap _systemRunPrepare(PreparedRun r) => r.toJson();
JsonMap _systemWhich(Map<String, String> r) => {'bins': r};
