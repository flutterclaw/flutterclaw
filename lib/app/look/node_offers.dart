import 'package:fc_phone/fc_phone.dart' show PhoneAbility;

import '../../words/words.dart';
import 'abilities.dart';

/// What a device offers, in the words of people, each thing once. [commands] are
/// those of the OpenClaw protocol, such as `camera.snap`. One this app does not
/// know is named as it is: it must not go unnoticed.
List<String> offersOf(Words words, Iterable<String> commands) => {
  for (final command in commands)
    switch (command.split('.').first) {
      'camera' => words.ability(PhoneAbility.camera),
      'location' => words.ability(PhoneAbility.location),
      'photos' => words.ability(PhoneAbility.photos),
      'contacts' => words.ability(PhoneAbility.contacts),
      'calendar' => words.ability(PhoneAbility.calendar),
      'reminders' => words.ability(PhoneAbility.reminders),
      'notifications' => words.ability(PhoneAbility.notifications),
      'health' => words.ability(PhoneAbility.health),
      'motion' => words.ability(PhoneAbility.motion),
      'screen' ||
      'computer' ||
      'mobile' ||
      'canvas' => words.ability(PhoneAbility.screen),
      'device' when command == 'device.apps' => words.ability(
        PhoneAbility.apps,
      ),
      'device' || 'watch' => words.ability(PhoneAbility.status),
      'fs' || 'file' || 'terminal' => words.inboxCanFiles,
      'browser' => words.inboxCanBrowser,
      'sms' => words.inboxCanMessages,
      'talk' || 'voice' => words.inboxCanVoice,
      'system' when command == 'system.notify' => words.inboxCanNotices,
      'system' => words.inboxCanCommands,
      _ => words.revealed(command),
    },
}.toList();

/// Whether one of [commands] can do anything at all on the device.
bool offersCommandLine(Iterable<String> commands) => commands.any(
  (command) => command.startsWith('system.') && command != 'system.notify',
);

/// One of the commands that stay off until the user allows them, as the title of
/// its switch.
String sensitiveCommand(Words words, String command) => switch (command) {
  'camera.snap' => words.phoneHelperPhotos,
  'camera.clip' => words.phoneHelperVideos,
  'camera.ptz.control' => words.phoneHelperMove,
  'screen.record' => words.phoneHelperScreen,
  'contacts.add' => words.phoneHelperContacts,
  'calendar.add' => words.phoneHelperEvents,
  'reminders.add' => words.phoneHelperReminders,
  'sms.send' => words.phoneHelperSend,
  'sms.search' => words.phoneHelperMessages,
  'health.summary' => words.phoneHelperHealth,
  _ => words.revealed(command),
};
