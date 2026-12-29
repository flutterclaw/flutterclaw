import 'package:fc_core/fc_core.dart';

/// The section with the email accounts of the owner.
JsonMap mailAccountsSchema(Phrases say, {required JsonMap idSchema}) => {
  'type': 'object',
  'title': say('Email accounts'),
  'description': say(
    'Passwords are kept in the secure storage of the phone, never here.',
  ),
  'propertyNames': idSchema,
  'additionalProperties': {
    'type': 'object',
    'properties': {
      'address': {
        'type': 'string',
        'title': say('Email address'),
        'pattern': r'^[^\s@]+@[^\s@]+$',
        'patternDescription': 'must be an email address',
      },
      'name': {
        'type': 'string',
        'title': say('Your name'),
        'description': say('What others see as the sender.'),
      },
      'imap': _mailServerIn(
        say,
        title: say('Server for incoming mail'),
        port: 993,
      ),
      'smtp': _mailServerIn(
        say,
        title: say('Server for outgoing mail'),
        port: 465,
      ),
    },
  },
};

JsonMap _mailServerIn(
  Phrases say, {
  required String title,
  required int port,
}) => {
  'type': 'object',
  'title': title,
  'properties': {
    'host': {
      'type': 'string',
      'title': say('Address'),
      'description': say('The name of the server, such as mail.example.com.'),
      'pattern': r'^[A-Za-z0-9.-]+$',
      'patternDescription': 'must be the name of a server',
    },
    'port': {
      'type': 'integer',
      'title': say('Port'),
      'description': say('Usually {port}.', {'port': port}),
      'minimum': 1,
      'maximum': 65535,
    },
    'security': {
      'type': 'string',
      'title': say('Encryption'),
      'description': say(
        'tls encrypts from the start. starttls begins without encryption and '
        'turns it on before anything else is said.',
      ),
      'enum': ['tls', 'starttls'],
    },
    'user': {
      'type': 'string',
      'title': say('User name'),
      'description': say('Only where it is not the email address.'),
    },
  },
};
