import 'package:fc_core/fc_core.dart';

import 'mail_schema.dart';

/// JSON Schema of `config.json`. Titles and descriptions are shown by clients
/// that build their settings page from it. The defaults of the runtime are the
/// `default`s written here, and nowhere else.
JsonMap configSchemaIn(Phrases say) => {
  r'$schema': 'https://json-schema.org/draft/2020-12/schema',
  'title': 'FlutterClaw',
  'type': 'object',
  'properties': {
    'model': {
      'type': 'object',
      'title': say('Model'),
      'properties': {
        'default': {
          'type': 'string',
          'title': say('Default model'),
          'description': say(
            'Used by agents without a model of their own. Written as '
            'provider/model.',
          ),
          'pattern': _modelPattern,
          'patternDescription': _modelHint,
        },
        'fallbacks': {
          'type': 'array',
          'title': say('Fallback models'),
          'description': say(
            'Tried in this order when a model does not answer. Without a list, '
            'your other accounts take over. An empty list means that no other '
            'model ever answers.',
          ),
          'items': {
            'type': 'string',
            'pattern': _modelPattern,
            'patternDescription': _modelHint,
          },
        },
      },
    },
    'auxiliary': {
      'type': 'object',
      'title': say('Helper model'),
      'properties': {
        'model': {
          'type': 'string',
          'title': say('Helper model'),
          'description': say(
            'Writes titles, summaries and reviews. Without one, the model of '
            'the agent does it.',
          ),
          'pattern': _modelPattern,
          'patternDescription': _modelHint,
        },
      },
    },
    'providers': {
      'type': 'object',
      'title': say('AI providers'),
      'description': say(
        'Keys are kept in the secure storage of the phone, never here.',
      ),
      'propertyNames': _idSchema,
      'additionalProperties': {
        'type': 'object',
        'properties': {
          'name': {
            'type': 'string',
            'title': say('Name'),
            'description': say('The name you see in lists.'),
          },
          'base_url': {
            'type': 'string',
            'title': say('Address'),
            'description': say('Where the server is, starting with https://.'),
            'pattern': r'^https?://[^\s@?#]+$',
            'patternDescription':
                'must be an http or https address without a password',
          },
          'wire': {
            'type': 'string',
            'title': say('Request format'),
            'description': say(
              'The protocol the server speaks. Most of them speak '
              'openai_chat.',
            ),
            'enum': [
              'openai_chat',
              'openai_responses',
              'anthropic_messages',
              'gemini',
              'bedrock',
            ],
          },
          'context_window': {
            'type': 'integer',
            'title': say('Context window'),
            'description': say(
              'How many tokens the models of this server can read, if what '
              'the app found out is wrong.',
            ),
            'minimum': 1024,
          },
          'region': {
            'type': 'string',
            'title': say('Region'),
            'description': say('The AWS region, for Amazon Bedrock.'),
          },
          'enabled': {
            'type': 'boolean',
            'title': say('Enabled'),
            'description': say(
              'On unless you turn it off, which keeps the settings and the key.',
            ),
          },
        },
      },
    },
    'agent': {
      'type': 'object',
      'title': say('Agent'),
      'properties': {
        'default': {
          'type': 'string',
          'title': say('Default agent'),
          'description': say(
            'Id of the agent that answers where no other one is chosen.',
          ),
          'default': 'default',
        },
        'max_turns': {
          'type': 'integer',
          'title': say('Model calls per turn'),
          'description': say(
            'After this many calls the agent stops and says how far it got. It '
            'stops earlier when it only repeats itself.',
          ),
          'minimum': 1,
          'maximum': 500,
          'default': 120,
        },
        'unattended_max_turns': {
          'type': 'integer',
          'title': say('Model calls per routine'),
          'description': say(
            'The same limit for routines and for helpers of an agent.',
          ),
          'minimum': 1,
          'maximum': 500,
          'default': 120,
        },
      },
    },
    'approvals': {
      'type': 'object',
      'title': say('Permissions'),
      'properties': {
        'mode': {
          'type': 'string',
          'title': say('Who gives permission'),
          'description': say(
            'manual asks you. smart lets a model allow what is harmless and '
            'asks you about the rest. off asks only before money is spent and '
            'about tools whose rule is ask.',
          ),
          'enum': ['manual', 'smart', 'off'],
          'default': 'manual',
        },
        'timeout': {
          'type': 'integer',
          'title': say('Time to answer'),
          'description': say(
            'When nobody answers for this many seconds, it counts as a no.',
          ),
          'minimum': 10,
          'maximum': 86400,
          'default': 300,
        },
        'tools': {
          'type': 'object',
          'title': say('Rules by tool'),
          'description': say(
            'By name of a tool or toolset, or by a pattern such as mcp-*. '
            'allow lets it run without asking, ask always asks, deny never '
            'lets it run.',
          ),
          'additionalProperties': {
            'type': 'string',
            'enum': ['allow', 'ask', 'deny'],
          },
          'default': <String, Object?>{},
        },
        'deny': {
          'type': 'array',
          'title': say('Forbidden commands'),
          'description': say(
            'Shell commands that never run, whoever asks. * stands for any '
            'text, as in git push*.',
          ),
          'items': {'type': 'string'},
          'default': const <Object?>[],
        },
      },
    },
    'compression': {
      'type': 'object',
      'title': say('Long chats'),
      'properties': {
        'enabled': {
          'type': 'boolean',
          'title': say('Summarize long chats'),
          'description': say(
            'Replaces the older part by a summary before the chat '
            'gets too long for the model. You still see all of it.',
          ),
          'default': true,
        },
        'threshold': {
          'type': 'number',
          'title': say('When to summarize'),
          'description': say(
            'How full the context window of the model may get: 0.5 is half.',
          ),
          'minimum': 0.1,
          'maximum': 0.95,
          'default': 0.5,
        },
      },
    },
    'memory': {
      'type': 'object',
      'title': say('Memory'),
      'properties': {
        'memory_enabled': {
          'type': 'boolean',
          'title': say('Notes of the agent'),
          'description': say(
            'Lets the agent keep notes in MEMORY.md and gives them to every '
            'new chat.',
          ),
          'default': true,
        },
        'user_profile_enabled': {
          'type': 'boolean',
          'title': say('What it knows about you'),
          'description': say(
            'Lets the agent keep what it learns about you in USER.md and '
            'gives it to every new chat.',
          ),
          'default': true,
        },
        'flush_min_turns': {
          'type': 'integer',
          'title': say('Remember before a summary'),
          'description': say(
            'When older messages are replaced by a summary, the agent first '
            'keeps what matters later in its memory, if at least this many '
            'of them are yours. 0 turns it off.',
          ),
          'minimum': 0,
          'maximum': 1000,
          'default': 6,
        },
        'memory_char_limit': {
          'type': 'integer',
          'title': say('Size of the notes'),
          'description': say(
            'At most this many characters. They are sent with every message, '
            'so more of them cost more.',
          ),
          'minimum': 200,
          'maximum': 20000,
          'default': 2200,
        },
        'user_char_limit': {
          'type': 'integer',
          'title': say('Size of your profile'),
          'description': say(
            'At most this many characters. They are sent with every message, '
            'so more of them cost more.',
          ),
          'minimum': 200,
          'maximum': 20000,
          'default': 1375,
        },
      },
    },
    'delegation': {
      'type': 'object',
      'title': say('Helpers'),
      'properties': {
        'max_concurrent_children': {
          'type': 'integer',
          'title': say('Helpers at the same time'),
          'description': say(
            'Helpers an agent starts for parts of a task. Further ones wait '
            'for their turn.',
          ),
          'minimum': 1,
          'maximum': 8,
          'default': 2,
        },
        'max_depth': {
          'type': 'integer',
          'title': say('Helpers of helpers'),
          'description': say(
            'How many levels of helpers there can be. With 1, helpers start no '
            'others. All levels count as helpers at the same time.',
          ),
          'minimum': 1,
          'maximum': 3,
          'default': 3,
        },
      },
    },
    'web': {
      'type': 'object',
      'title': say('Web'),
      'properties': {
        'search_backend': {
          'type': 'string',
          'title': say('Search service'),
          'description': say(
            'auto, searxng, brave, tavily or duckduckgo. auto takes the first '
            'of them that is set up. Brave and Tavily need a key.',
          ),
          'default': 'auto',
        },
        'search_fallback': {
          'type': 'boolean',
          'title': say('Let DuckDuckGo step in'),
          'description': say(
            'When Brave or Tavily is chosen and does not work, DuckDuckGo gets '
            'the search words instead. With auto it always does. Searches on '
            'your own server never go anywhere else.',
          ),
          'default': false,
        },
        'searxng_url': {
          'type': 'string',
          'title': say('Address of SearXNG'),
          'description': say('Your own search server, if you have one.'),
          'pattern': r'^https?://[^\s@?#]+$',
          'patternDescription':
              'must be an http or https address without a password',
        },
        'local_hosts': {
          'type': 'array',
          'title': say('Devices at home that agents may open'),
          'description': say(
            'Names or addresses in your own network, such as nas.local or '
            '192.168.1.20:8080. Agents open pages there and download files '
            'from there. All others in your network stay closed to them.',
          ),
          'items': {'type': 'string'},
          'default': const <Object?>[],
        },
      },
    },
    'stt': {
      'type': 'object',
      'title': say('Voice notes'),
      'description': say(
        'How recordings become text for models that cannot hear.',
      ),
      'properties': {
        'enabled': {
          'type': 'boolean',
          'title': say('Turn voice notes into text'),
          'description': say(
            'When this is off, agents are told that there is a voice note they '
            'cannot hear.',
          ),
          'default': true,
        },
        'provider': {
          'type': 'string',
          'title': say('Who turns them into text'),
          'description': say(
            'Id of an AI provider, such as openai, groq, mistral, gemini or '
            'openrouter. local uses only the speech recognition of the phone. '
            'auto takes the first connected account that can, and the phone '
            'after that.',
          ),
          'default': 'auto',
        },
        'language': {
          'type': 'string',
          'title': say('Language you speak'),
          'description': say(
            'Two letters, such as en. If it is empty, the language is detected.',
          ),
          'pattern': r'^([A-Za-z]{2,3})?$',
          'patternDescription': 'must be a language code such as en, or empty',
          'default': '',
        },
      },
      'additionalProperties': {
        'type': 'object',
        'title': say('An AI provider'),
        'properties': {
          'model': {
            'type': 'string',
            'title': say('Model'),
            'description': say(
              'Which model of this AI provider turns recordings into text. '
              'Without it, a good one is chosen.',
            ),
          },
        },
      },
    },
    'image_gen': {
      'type': 'object',
      'title': say('Making pictures'),
      'properties': {
        'provider': {
          'type': 'string',
          'title': say('Who makes them'),
          'description': say(
            'Id of an AI provider: openai, gemini, openrouter or xai, or of a '
            'server you added. auto takes the first connected account that '
            'can. off never makes pictures.',
          ),
          'default': 'auto',
        },
        'model': {
          'type': 'string',
          'title': say('Model'),
          'description': say(
            'Which model of this AI provider makes pictures. Without it, a '
            'good one is chosen. Any server with the interface of OpenAI can '
            'make them once its model is named here.',
          ),
        },
      },
    },
    'voice_call': {
      'type': 'object',
      'title': say('Voice calls'),
      'description': say(
        'Talking with an agent over an open connection, in which the AI '
        'provider itself hears and speaks.',
      ),
      'properties': {
        'provider': {
          'type': 'string',
          'title': say('Who holds them'),
          'description': say(
            'Id of an AI provider, such as gemini. auto uses the account of '
            'the agent, if it can hold calls. off never does: then the phone '
            'turns speech into text and reads answers aloud.',
          ),
          'default': 'auto',
        },
        'model': {
          'type': 'string',
          'title': say('Model'),
          'description': say(
            'Which model of this AI provider holds the calls. Without it, a '
            'good one is chosen.',
          ),
        },
        'voice': {
          'type': 'string',
          'title': say('Voice'),
          'description': say(
            'Name of the voice, such as Kore. Without it, the AI provider '
            'chooses.',
          ),
        },
      },
    },
    'skills': {
      'type': 'object',
      'title': say('Skills'),
      'properties': {
        'hub_url': {
          'type': 'string',
          'title': say('Skill hub'),
          'description': say(
            'Where skills are searched for and installed from.',
          ),
          'pattern': r'^https?://[^\s@?#]+$',
          'patternDescription':
              'must be an http or https address without a password',
          'default': 'https://clawhub.ai',
        },
      },
    },
    'cron': {
      'type': 'object',
      'title': say('Routines'),
      'properties': {
        'enabled': {
          'type': 'boolean',
          'title': say('Run routines'),
          'description': say(
            'When this is off no routine starts by itself. You can still '
            'start one by hand.',
          ),
          'default': true,
        },
        'event_runs_per_day': {
          'type': 'integer',
          'title': say('Runs a day when something happens'),
          'description': say(
            'How often one routine that waits for something to happen may run '
            'in 24 hours. What happens after that waits.',
          ),
          'minimum': 1,
          'maximum': 1000,
          'default': 50,
        },
      },
    },
    'email_accounts': mailAccountsSchema(say, idSchema: _idSchema),
    'mcp_servers': {
      'type': 'object',
      'title': say('MCP servers'),
      'description': say('Servers that give agents more tools, by name.'),
      'propertyNames': _idSchema,
      'additionalProperties': {
        'type': 'object',
        'properties': {
          'url': {
            'type': 'string',
            'title': say('Address'),
            'description': say('Where the server is, starting with https://.'),
            // A path may have an @ in it, as in /@owner/server.
            'pattern': r'^https?://[^\s@/?#]+(?:[/?#]\S*)?$',
            'patternDescription':
                'must be an http or https address without a password',
          },
          'command': {
            'type': 'string',
            'title': say('Command'),
            'description': say(
              'Instead of an address: the program that is the server, such as '
              'npx. It runs in the Linux of the phone. Only the app on the phone '
              'adds or changes one.',
            ),
          },
          'args': {
            'type': 'array',
            'title': say('Arguments of the command'),
            'description': say(
              r'What follows the command. ${NAME} stands for one of its '
              'variables.',
            ),
            'items': {'type': 'string'},
          },
          'env': {
            'type': 'object',
            'title': say('Variables of the command'),
            'description': say(
              r'Environment variables. ${NAME} stands for the value in the '
              'secure storage of the phone.',
            ),
            'additionalProperties': {'type': 'string'},
          },
          'workspace': {
            'type': 'string',
            'title': say('Agent whose files the command may use'),
            'description': say(
              'Id of an agent. Without this setting the command sees no files of '
              'the agents.',
            ),
          },
          'title': {
            'type': 'string',
            'title': say('Name for people'),
            'description': say(
              'What the app and the agents call it. Without this setting it is '
              'the name of the entry.',
            ),
          },
          'enabled': {
            'type': 'boolean',
            'title': say('Enabled'),
            'description': say(
              'On unless you turn it off, which keeps the settings and the '
              'token.',
            ),
          },
          'agents': {
            'type': 'array',
            'title': say('Agents that may use it'),
            'description': say(
              'Ids of agents. Without this setting all of them may use it, '
              'with an empty list none.',
            ),
            'items': {'type': 'string'},
          },
        },
      },
    },
    'channels': {
      'type': 'object',
      'title': say('Messengers'),
      'description': say(
        'Bot tokens are kept in the secure storage of the phone, never here.',
      ),
      'propertyNames': _idSchema,
      'additionalProperties': {
        'type': 'object',
        'properties': {
          'enabled': {
            'type': 'boolean',
            'title': say('Enabled'),
            'description': say(
              'Off until you turn it on. Turning it off keeps the settings '
              'and the token.',
            ),
          },
          'agent': {
            'type': 'string',
            'title': say('Agent'),
            'description': say(
              'Id of the agent that answers. Without one, the default agent '
              'does. Empty after its agent was deleted: then nobody answers.',
            ),
          },
          'dm_policy': {
            'type': 'string',
            'title': say('Direct messages'),
            'description': say(
              'ask lets you decide about each new sender and is the default. '
              'allowlist answers only the people listed here. open answers '
              'everybody, strangers with few tools and no memory. off answers '
              'nobody, not even you, except in your chat with yourself.',
            ),
            'enum': ['ask', 'allowlist', 'open', 'off'],
          },
          'allow_from': {
            ..._senders,
            'title': say('People who may write'),
            'description': say(
              'Ids of the people the agent answers in direct messages, '
              'besides you.',
            ),
          },
          'owners': {
            ..._senders,
            'title': say('Your own accounts'),
            'description': say(
              'Ids of your accounts in this messenger. Only they can give '
              'permission from a chat.',
            ),
          },
          'groups': {
            'type': 'object',
            'title': say('Groups'),
            'description': say(
              'Groups the agent answers in, by chat id. In another one it '
              'answers people who may write to it when they mention it, and '
              'asks you about the others.',
            ),
            'additionalProperties': {
              'type': 'object',
              'properties': {
                'enabled': {
                  'type': 'boolean',
                  'title': say('Enabled'),
                  'description': say(
                    'Off until you turn it on. Turning it off keeps the '
                    'settings.',
                  ),
                },
                'require_mention': {
                  'type': 'boolean',
                  'title': say('Only when mentioned'),
                  'description': say(
                    'The agent answers only messages that mention it, reply '
                    'to it or go on with it in a thread. On unless you turn '
                    'it off.',
                  ),
                },
                'allow_from': {
                  ..._senders,
                  'title': say('People who may write'),
                  'description': say(
                    'Ids of people in this group. Without this setting '
                    'everybody in the group may write, with an empty list only '
                    'you.',
                  ),
                },
                'agent': {
                  'type': 'string',
                  'title': say('Agent'),
                  'description': say(
                    'Id of the agent for this group. Without one, the agent '
                    'of the messenger answers.',
                  ),
                },
              },
            },
          },
          'show_progress': {
            'type': 'boolean',
            'title': say('Show progress'),
            'description': say(
              'Shows in the chat what the agent writes while it works, keeps it '
              'there, and marks your message when the agent takes it on. On '
              'unless you turn it off.',
            ),
          },
          'voice_replies': {
            'type': 'boolean',
            'title': say('Answer voice notes aloud'),
            'description': say(
              'Sends a voice message with the answer to a voice note, spoken '
              'by the voice of the phone. On unless you turn it off.',
            ),
          },
        },
      },
    },
    'gateway': {
      'type': 'object',
      'title': say('Gateway'),
      'description': say('Clients that connect to this phone.'),
      'properties': {
        'enabled': {
          'type': 'boolean',
          'title': say('Accept clients'),
          'description': say(
            'Lets Hermes and OpenClaw clients use this phone.',
          ),
          'default': true,
        },
        'lan': {
          'type': 'boolean',
          'title': say('Reachable from the local network'),
          'description': say(
            'Lets devices in the same network connect, which have to sign in '
            'first. What they send and read is not encrypted there.',
          ),
          'default': false,
        },
        'port': {
          ..._port,
          'title': say('Port'),
          'description': say('Where Hermes clients connect.'),
          'default': 9120,
        },
        'openclaw_port': {
          ..._port,
          'title': say('Port for OpenClaw clients'),
          'description': say('OpenClaw apps try port 18789 by themselves.'),
          'default': 18789,
        },
        'allowed_hosts': {
          'type': 'array',
          'title': say('Names of this phone'),
          'description': say(
            'Host names under which clients reach the phone, besides its '
            'addresses, its names at home such as phone.local or phone.lan, and '
            '*.ts.net.',
          ),
          'items': {'type': 'string'},
          'default': const <Object?>[],
        },
        'allowed_origins': {
          'type': 'array',
          'title': say('Web pages that may connect'),
          'description': say(
            'Their addresses, such as https://chat.example.com. All other web '
            'pages are refused.',
          ),
          'items': {'type': 'string'},
          'default': const <Object?>[],
        },
        'peer_api': {
          'type': 'boolean',
          'title': say('API server for other agents'),
          'description': say(
            'Lets other programs give your agents tasks and talk to them as if '
            'they were a server of OpenAI. Each needs a key of its own.',
          ),
          'default': true,
        },
        'peer_api_port': {
          ..._port,
          'title': say('Port of the API server'),
          'description': say(
            'Programs made for Hermes try port 8642 by themselves.',
          ),
          'default': 8642,
        },
        'nodes': {
          'type': 'object',
          'title': say('Devices that help'),
          'properties': {
            'commands': {
              'type': 'object',
              'title': say('Commands'),
              'properties': {
                'allow': {
                  'type': 'array',
                  'title': say(
                    'Commands that are allowed besides the usual ones',
                  ),
                  'description': say(
                    'Names of OpenClaw such as camera.snap or screen.record. '
                    'Agents can use them only if they are listed here.',
                  ),
                  'items': {'type': 'string'},
                  'default': const <Object?>[],
                },
                'deny': {
                  'type': 'array',
                  'title': say('Commands that are never run'),
                  'description': say(
                    'Names of OpenClaw. They are refused on every device.',
                  ),
                  'items': {'type': 'string'},
                  'default': const <Object?>[],
                },
              },
            },
          },
        },
      },
    },
    'energy': {
      'type': 'object',
      'title': say('Energy'),
      'properties': {
        'mode': {
          'type': 'string',
          'title': say('When agents can be reached'),
          'description': say(
            'open: while the app is open. charging: also while the phone '
            'charges. always: all the time, on iOS until the system ends the '
            'app. auto: always once the phone has an agent and an account, '
            'otherwise open.',
          ),
          'default': 'auto',
        },
        'reliability': {
          'type': 'string',
          'title': say('How well agents can be reached'),
          'description': say(
            'While they can be reached all the time, on Android only. auto: '
            'the phone stays awake while it charges, and on battery while '
            'WhatsApp, Discord, Slack or Signal is connected. '
            'Otherwise it looks at its connections every few minutes. '
            'maximum: it always stays awake, which needs much more battery. '
            'saving: it never stays awake for this, and answers can be late.',
          ),
          'default': 'auto',
        },
        'cheaper_model': {
          'type': 'boolean',
          'title': say('Cheaper model on an almost empty battery'),
          'description': say(
            'At 10 % and below, without a charger, a cheaper model of a '
            'connected account answers when nobody waits in the app, if it '
            'can do the same.',
          ),
          'default': true,
        },
      },
    },
  },
};

/// The schema to check with. For people, use [configSchemaIn].
final JsonMap configSchema = configSchemaIn(const Phrases());

const String _modelPattern = r'^[a-z0-9][a-z0-9_-]*/\S+$';
const String _modelHint = 'must have the form provider/model';

const JsonMap _idSchema = {
  'type': 'string',
  'pattern': r'^[a-z0-9][a-z0-9_-]{0,63}$',
  'patternDescription':
      'may only contain lowercase letters, digits, - and _ in its name',
};

const JsonMap _senders = {
  'type': 'array',
  'items': {'type': 'string'},
};

const JsonMap _port = {'type': 'integer', 'minimum': 1024, 'maximum': 65535};
