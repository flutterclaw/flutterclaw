import 'package:fc_core/fc_core.dart' show revealed;
import 'package:fc_phone/fc_phone.dart' show PhoneAbility;

import '../../app/look/abilities.dart';
import '../../words/words.dart';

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
      _ => revealed(command),
    },
}.toList();

/// Whether one of [commands] can do anything at all on the device.
bool offersCommandLine(Iterable<String> commands) => commands.any(
  (command) => command.startsWith('system.') && command != 'system.notify',
);
