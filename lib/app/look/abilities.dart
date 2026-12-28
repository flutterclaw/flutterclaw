import 'package:fc_design/fc_design.dart' show FcIcon;
import 'package:fc_phone/fc_phone.dart' show Access, LentAction, PhoneAbility;

import '../../words/words.dart';
import 'deeds.dart';

/// What agents can use on this phone, as it is shown everywhere.
extension AbilityLook on PhoneAbility {
  FcIcon get icon => switch (this) {
    PhoneAbility.calendar => FcIcon.calendar,
    PhoneAbility.reminders => FcIcon.reminders,
    PhoneAbility.contacts => FcIcon.contacts,
    PhoneAbility.location => FcIcon.location,
    PhoneAbility.health => FcIcon.health,
    PhoneAbility.motion => FcIcon.motion,
    PhoneAbility.photos => FcIcon.photos,
    PhoneAbility.camera => FcIcon.camera,
    PhoneAbility.alarms => FcIcon.alarm,
    PhoneAbility.notifications => FcIcon.notifications,
    PhoneAbility.notices => FcIcon.notifications,
    PhoneAbility.messages => FcIcon.message,
    PhoneAbility.clipboard => FcIcon.clipboard,
    PhoneAbility.media => FcIcon.music,
    PhoneAbility.status => FcIcon.phone,
    PhoneAbility.apps => FcIcon.apps,
    PhoneAbility.shortcuts => FcIcon.apps,
    PhoneAbility.screen => FcIcon.screen,
    PhoneAbility.shell => FcIcon.terminal,
  };
}

extension LentActionLook on LentAction {
  Deed get deed => switch (this) {
    LentAction.readEvents => Deed.readCalendar,
    LentAction.createEvent => Deed.addEvent,
    LentAction.changeEvent => Deed.changeEvent,
    LentAction.readReminders => Deed.readReminders,
    LentAction.createReminder => Deed.addReminder,
    LentAction.changeReminder => Deed.changeReminder,
    LentAction.completeReminder => Deed.completeReminder,
    LentAction.searchContacts => Deed.readContacts,
    LentAction.createContact => Deed.addContact,
    LentAction.locate => Deed.locate,
    LentAction.readHealth => Deed.readHealth,
    LentAction.logHealth => Deed.logHealth,
    LentAction.readMotion || LentAction.countSteps => Deed.readActivity,
    LentAction.readPhotos => Deed.readPhotos,
    LentAction.takePicture || LentAction.film => Deed.useCamera,
    LentAction.readAlarms => Deed.readAlarms,
    LentAction.setAlarm => Deed.setAlarm,
    LentAction.startTimer => Deed.startTimer,
    LentAction.cancelAlarm => Deed.cancelAlarm,
    LentAction.readNotifications => Deed.readNotifications,
    LentAction.openNotification => Deed.openNotification,
    LentAction.dismissNotification => Deed.removeNotification,
    LentAction.answerNotification => Deed.answerNotification,
    LentAction.showNotice => Deed.showNotice,
    LentAction.readStatus => Deed.checkPhone,
    LentAction.listApps => Deed.readApps,
    LentAction.runCommand => Deed.runCommand,
    LentAction.readFile => Deed.readFile,
    LentAction.writeFile => Deed.writeFile,
    LentAction.searchFiles => Deed.findFiles,
    LentAction.manageProcess => Deed.watchCommand,
  };
}

extension AbilityWords on Words {
  String ability(PhoneAbility ability) => switch (ability) {
    PhoneAbility.calendar => abilityCalendar,
    PhoneAbility.reminders => abilityReminders,
    PhoneAbility.contacts => abilityContacts,
    PhoneAbility.location => abilityLocation,
    PhoneAbility.health => abilityHealth,
    PhoneAbility.motion => abilityMotion,
    PhoneAbility.photos => abilityPhotos,
    PhoneAbility.camera => abilityCamera,
    PhoneAbility.alarms => abilityAlarms,
    PhoneAbility.notifications => abilityNotifications,
    PhoneAbility.notices => abilityNotices,
    PhoneAbility.messages => abilityMessages,
    PhoneAbility.clipboard => abilityClipboard,
    PhoneAbility.media => abilityMedia,
    PhoneAbility.status => abilityStatus,
    PhoneAbility.apps => abilityApps,
    PhoneAbility.shortcuts => abilityShortcuts,
    PhoneAbility.screen => abilityScreen,
    PhoneAbility.shell => abilityShell,
  };

  /// What agents do with it.
  String aboutAbility(PhoneAbility ability) => switch (ability) {
    PhoneAbility.calendar => abilityCalendarMore,
    PhoneAbility.reminders => abilityRemindersMore,
    PhoneAbility.contacts => abilityContactsMore,
    PhoneAbility.location => abilityLocationMore,
    PhoneAbility.health => abilityHealthMore,
    PhoneAbility.motion => abilityMotionMore,
    PhoneAbility.photos => abilityPhotosMore,
    PhoneAbility.camera => abilityCameraMore,
    PhoneAbility.alarms => abilityAlarmsMore,
    PhoneAbility.notifications => abilityNotificationsMore,
    PhoneAbility.notices => abilityNoticesMore,
    PhoneAbility.messages => abilityMessagesMore,
    PhoneAbility.clipboard => abilityClipboardMore,
    PhoneAbility.media => abilityMediaMore,
    PhoneAbility.status => abilityStatusMore,
    PhoneAbility.apps => abilityAppsMore,
    PhoneAbility.shortcuts => abilityShortcutsMore,
    PhoneAbility.screen => abilityScreenMore,
    PhoneAbility.shell => abilityShellMore,
  };

  String access(Access access) => switch (access) {
    Access.off => abilityOff,
    Access.ask => abilityAsk,
    Access.on => abilityOn,
  };

  /// "New event", "Your steps".
  String lent(LentAction action) => switch (action) {
    LentAction.readEvents => lendDoReadEvents,
    LentAction.createEvent => lendDoCreateEvent,
    LentAction.changeEvent => lendDoChangeEvent,
    LentAction.readReminders => lendDoReadReminders,
    LentAction.createReminder => lendDoCreateReminder,
    LentAction.changeReminder => lendDoChangeReminder,
    LentAction.completeReminder => lendDoCompleteReminder,
    LentAction.searchContacts => lendDoSearchContacts,
    LentAction.createContact => lendDoCreateContact,
    LentAction.locate => lendDoLocate,
    LentAction.readHealth => lendDoReadHealth,
    LentAction.logHealth => lendDoLogHealth,
    LentAction.readMotion => lendDoReadMotion,
    LentAction.countSteps => lendDoCountSteps,
    LentAction.readPhotos => lendDoReadPhotos,
    LentAction.takePicture => lendDoTakePicture,
    LentAction.film => lendDoFilm,
    LentAction.readAlarms => lendDoReadAlarms,
    LentAction.setAlarm => lendDoSetAlarm,
    LentAction.startTimer => lendDoStartTimer,
    LentAction.cancelAlarm => lendDoCancelAlarm,
    LentAction.readNotifications => lendDoReadNotifications,
    LentAction.openNotification => lendDoOpenNotification,
    LentAction.dismissNotification => lendDoDismissNotification,
    LentAction.answerNotification => lendDoAnswerNotification,
    LentAction.showNotice => lendDoShowNotice,
    LentAction.readStatus => lendDoReadStatus,
    LentAction.listApps => lendDoListApps,
    LentAction.runCommand => lendDoRunCommand,
    LentAction.readFile => lendDoReadFile,
    LentAction.writeFile => lendDoWriteFile,
    LentAction.searchFiles => lendDoSearchFiles,
    LentAction.manageProcess => lendDoManageProcess,
  };
}
