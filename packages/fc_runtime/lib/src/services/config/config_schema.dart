import 'package:fc_core/fc_core.dart';

/// JSON Schema of `config.json`. Titles and descriptions are shown by clients
/// that build their settings page from it. The defaults of the runtime are the
/// `default`s written here, and nowhere else.
const JsonMap configSchema = {
  r'$schema': 'https://json-schema.org/draft/2020-12/schema',
  'title': 'FlutterClaw',
  'type': 'object',
  'properties': {
    'model': {
      'type': 'object',
      'title': 'Model',
      'properties': {
        'default': {
          'type': 'string',
          'title': 'Default model',
          'description':
              'Used by agents without a model of their own. Written as '
              'provider/model.',
          'pattern': _modelPattern,
          'patternDescription': _modelHint,
        },
        'fallbacks': {
          'type': 'array',
          'title': 'Fallback models',
          'description':
              'Tried in this order when the default model fails. Empty means '
              'that the agent never switches models.',
          'items': {
            'type': 'string',
            'pattern': _modelPattern,
            'patternDescription': _modelHint,
          },
          'default': <Object?>[],
        },
      },
    },
    'auxiliary': {
      'type': 'object',
      'title': 'Helper model',
      'properties': {
        'model': {
          'type': 'string',
          'title': 'Helper model',
          'description':
              'Writes titles, summaries and reviews. Without one, the model of '
              'the agent does it.',
          'pattern': _modelPattern,
          'patternDescription': _modelHint,
        },
      },
    },
    'providers': {
      'type': 'object',
      'title': 'Model providers',
      'description': 'Keys are kept in the keychain of the phone, never here.',
      'propertyNames': _idSchema,
      'additionalProperties': {
        'type': 'object',
        'properties': {
          'name': {
            'type': 'string',
            'title': 'Name',
            'description': 'The name you see in lists.',
          },
          'base_url': {
            'type': 'string',
            'title': 'Address',
            'description': 'Where the server is, starting with https://.',
            'pattern': r'^https?://[^\s@?#]+$',
            'patternDescription':
                'must be an http or https address without a password',
          },
          'wire': {
            'type': 'string',
            'title': 'Request format',
            'description':
                'The protocol the server speaks. Most of them speak '
                'openai_chat.',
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
            'title': 'Context window',
            'description':
                'How many tokens the models of this server can read, if what '
                'the app found out is wrong.',
            'minimum': 1024,
          },
          'region': {
            'type': 'string',
            'title': 'Region',
            'description': 'The AWS region, for Amazon Bedrock.',
          },
          'enabled': {
            'type': 'boolean',
            'title': 'Enabled',
            'description':
                'On unless you turn it off, which keeps the settings and the '
                'key.',
          },
        },
      },
    },
    'agent': {
      'type': 'object',
      'title': 'Agent',
      'properties': {
        'default': {
          'type': 'string',
          'title': 'Default agent',
          'description':
              'Id of the agent that answers where no other one is chosen.',
          'default': 'default',
        },
        'max_turns': {
          'type': 'integer',
          'title': 'Model calls per turn',
          'description':
              'After this many calls the agent stops and says how far it came.',
          'minimum': 1,
          'maximum': 500,
          'default': 60,
        },
        'unattended_max_turns': {
          'type': 'integer',
          'title': 'Model calls per routine',
          'description':
              'The same limit for routines and for helpers of an agent.',
          'minimum': 1,
          'maximum': 500,
          'default': 30,
        },
      },
    },
    'approvals': {
      'type': 'object',
      'title': 'Approvals',
      'properties': {
        'mode': {
          'type': 'string',
          'title': 'Who approves',
          'description':
              'manual asks you. smart lets a model approve what is harmless and '
              'asks you about the rest. off asks only before money is spent '
              'and about tools whose rule is ask.',
          'enum': ['manual', 'smart', 'off'],
          'default': 'manual',
        },
        'timeout': {
          'type': 'integer',
          'title': 'Time to answer',
          'description':
              'After this many seconds without an answer the request is '
              'denied.',
          'minimum': 10,
          'maximum': 86400,
          'default': 300,
        },
        'tools': {
          'type': 'object',
          'title': 'Rules by tool',
          'description':
              'By name of a tool or toolset, or by a pattern such as mcp-*. '
              'allow lets it run without asking, ask always asks, deny never '
              'lets it run.',
          'additionalProperties': {
            'type': 'string',
            'enum': ['allow', 'ask', 'deny'],
          },
          'default': <String, Object?>{},
        },
        'deny': {
          'type': 'array',
          'title': 'Forbidden commands',
          'description':
              'Shell commands that never run, whoever asks. * stands for any '
              'text, as in git push*.',
          'items': {'type': 'string'},
          'default': <Object?>[],
        },
      },
    },
    'compression': {
      'type': 'object',
      'title': 'Long conversations',
      'properties': {
        'enabled': {
          'type': 'boolean',
          'title': 'Summarize long conversations',
          'description':
              'Replaces the older part by a summary before the conversation '
              'gets too long for the model. You still see all of it.',
          'default': true,
        },
        'threshold': {
          'type': 'number',
          'title': 'When to summarize',
          'description':
              'How full the context window of the model may get: 0.5 is half.',
          'minimum': 0.1,
          'maximum': 0.95,
          'default': 0.5,
        },
      },
    },
    'memory': {
      'type': 'object',
      'title': 'Memory',
      'properties': {
        'memory_enabled': {
          'type': 'boolean',
          'title': 'Notes of the agent',
          'description':
              'Lets the agent keep notes in MEMORY.md and gives them to every '
              'new conversation.',
          'default': true,
        },
        'user_profile_enabled': {
          'type': 'boolean',
          'title': 'What it knows about you',
          'description':
              'Lets the agent keep what it learns about you in USER.md and '
              'gives it to every new conversation.',
          'default': true,
        },
        'memory_char_limit': {
          'type': 'integer',
          'title': 'Size of the notes',
          'description':
              'At most this many characters. They are sent with every message, '
              'so more of them cost more.',
          'minimum': 200,
          'maximum': 20000,
          'default': 2200,
        },
        'user_char_limit': {
          'type': 'integer',
          'title': 'Size of your profile',
          'description':
              'At most this many characters. They are sent with every message, '
              'so more of them cost more.',
          'minimum': 200,
          'maximum': 20000,
          'default': 1375,
        },
      },
    },
    'delegation': {
      'type': 'object',
      'title': 'Subagents',
      'properties': {
        'max_concurrent_children': {
          'type': 'integer',
          'title': 'Subagents at the same time',
          'description':
              'Helpers an agent starts for parts of a task. Further ones wait '
              'for their turn.',
          'minimum': 1,
          'maximum': 8,
          'default': 2,
        },
      },
    },
    'web': {
      'type': 'object',
      'title': 'Web',
      'properties': {
        'search_backend': {
          'type': 'string',
          'title': 'Search service',
          'description':
              'auto, searxng, brave, tavily or duckduckgo. auto takes the first '
              'of them that is set up. Brave and Tavily need a key.',
          'default': 'auto',
        },
        'searxng_url': {
          'type': 'string',
          'title': 'Address of SearXNG',
          'description': 'Your own search server, if you have one.',
          'pattern': r'^https?://[^\s@?#]+$',
          'patternDescription':
              'must be an http or https address without a password',
        },
      },
    },
    'skills': {
      'type': 'object',
      'title': 'Skills',
      'properties': {
        'hub_url': {
          'type': 'string',
          'title': 'Skill hub',
          'description': 'Where skills are searched for and installed from.',
          'pattern': r'^https?://[^\s@?#]+$',
          'patternDescription':
              'must be an http or https address without a password',
          'default': 'https://clawhub.ai',
        },
      },
    },
    'cron': {
      'type': 'object',
      'title': 'Routines',
      'properties': {
        'enabled': {
          'type': 'boolean',
          'title': 'Run routines',
          'description':
              'When this is off no routine starts by itself. You can still '
              'start one by hand.',
          'default': true,
        },
      },
    },
    'mcp_servers': {
      'type': 'object',
      'title': 'MCP servers',
      'description': 'Servers that give agents more tools, by name.',
      'propertyNames': _idSchema,
      'additionalProperties': {
        'type': 'object',
        'properties': {
          'url': {
            'type': 'string',
            'title': 'Address',
            'description': 'Where the server is, starting with https://.',
            'pattern': r'^https?://[^\s@]+$',
            'patternDescription':
                'must be an http or https address without a password',
          },
          'enabled': {
            'type': 'boolean',
            'title': 'Enabled',
            'description':
                'On unless you turn it off, which keeps the settings and the '
                'token.',
          },
          'agents': {
            'type': 'array',
            'title': 'Agents that may use it',
            'description':
                'Ids of agents. Without this setting all of them may use it, '
                'with an empty list none.',
            'items': {'type': 'string'},
          },
        },
      },
    },
    'channels': {
      'type': 'object',
      'title': 'Channels',
      'description': 'Bot tokens are kept in the keychain, never here.',
      'propertyNames': _idSchema,
      'additionalProperties': {
        'type': 'object',
        'properties': {
          'enabled': {
            'type': 'boolean',
            'title': 'Enabled',
            'description':
                'Off until you turn it on. Turning it off keeps the settings '
                'and the token.',
          },
          'agent': {
            'type': 'string',
            'title': 'Agent',
            'description':
                'Id of the agent that answers. Without one, the default agent '
                'does. Empty after its agent was deleted: then nobody answers.',
          },
          'dm_policy': {
            'type': 'string',
            'title': 'Direct messages',
            'description':
                'ask lets you decide about each new sender and is the default. '
                'allowlist answers only the people listed here. off answers '
                'nobody, not even you.',
            'enum': ['ask', 'allowlist', 'off'],
          },
          'allow_from': {
            ..._senders,
            'title': 'People who may write',
            'description':
                'Ids of the people the agent answers in direct messages, '
                'besides you.',
          },
          'owners': {
            ..._senders,
            'title': 'Your own accounts',
            'description':
                'Ids of your accounts on this channel. Only they can approve '
                'actions from a chat.',
          },
          'groups': {
            'type': 'object',
            'title': 'Groups',
            'description':
                'Groups the agent answers in, by chat id. It asks you when it '
                'is addressed in another one.',
            'additionalProperties': {
              'type': 'object',
              'properties': {
                'enabled': {
                  'type': 'boolean',
                  'title': 'Enabled',
                  'description':
                      'Off until you turn it on. Turning it off keeps the '
                      'settings.',
                },
                'require_mention': {
                  'type': 'boolean',
                  'title': 'Only when addressed',
                  'description':
                      'The agent answers only messages that mention it or reply '
                      'to it. On unless you turn it off.',
                },
                'allow_from': {
                  ..._senders,
                  'title': 'People who may write',
                  'description':
                      'Ids of people in this group. Without this setting '
                      'everybody in the group may write, with an empty list '
                      'only you.',
                },
                'agent': {
                  'type': 'string',
                  'title': 'Agent',
                  'description':
                      'Id of the agent for this group. Without one, the agent '
                      'of the channel answers.',
                },
              },
            },
          },
          'show_progress': {
            'type': 'boolean',
            'title': 'Show progress',
            'description':
                'Says in the chat what the agent is doing. On unless you turn '
                'it off.',
          },
        },
      },
    },
    'gateway': {
      'type': 'object',
      'title': 'Gateway',
      'description': 'Clients that connect to this phone.',
      'properties': {
        'enabled': {
          'type': 'boolean',
          'title': 'Accept clients',
          'description': 'Lets Hermes and OpenClaw clients use this phone.',
          'default': true,
        },
        'lan': {
          'type': 'boolean',
          'title': 'Reachable from the local network',
          'description':
              'Lets devices in the same network connect, which have to sign in '
              'first. What they send and read is not encrypted there.',
          'default': false,
        },
        'port': {
          ..._port,
          'title': 'Port',
          'description': 'Where Hermes clients connect.',
          'default': 9120,
        },
        'openclaw_port': {
          ..._port,
          'title': 'Port for OpenClaw clients',
          'description': 'Those clients try 18789 by themselves.',
          'default': 18789,
        },
        'allowed_hosts': {
          'type': 'array',
          'title': 'Names of this phone',
          'description':
              'Host names under which clients reach the phone, besides its '
              'addresses, *.local and *.ts.net.',
          'items': {'type': 'string'},
          'default': <Object?>[],
        },
        'allowed_origins': {
          'type': 'array',
          'title': 'Web pages that may connect',
          'description':
              'Their addresses, such as https://chat.example.com. All other web '
              'pages are refused.',
          'items': {'type': 'string'},
          'default': <Object?>[],
        },
        'peer_api': {
          'type': 'boolean',
          'title': 'API server for other agents',
          'description':
              'Lets other programs talk to your agents as if they were a server '
              'of OpenAI. Each needs a key of its own.',
          'default': false,
        },
        'peer_api_port': {
          ..._port,
          'title': 'Port of the API server',
          'description': 'Those programs try 8642 by themselves.',
          'default': 8642,
        },
      },
    },
    'energy': {
      'type': 'object',
      'title': 'Energy',
      'properties': {
        'mode': {
          'type': 'string',
          'title': 'When agents can be reached',
          'description':
              'open: while the app is open. charging: also while the phone '
              'charges. always: all the time, on Android only. auto: always '
              'once a messenger or your network needs it, otherwise open.',
          'default': 'auto',
        },
      },
    },
  },
};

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
