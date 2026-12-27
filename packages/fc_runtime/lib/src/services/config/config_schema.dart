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
              'For agents without a model of their own, as provider/model.',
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
            'description': 'The API the server understands.',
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
            'description': 'Tokens the models of this server can read.',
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
            'description': 'Turning it off keeps the settings.',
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
          'description': 'Id of the agent that answers when none is named.',
          'default': 'default',
        },
        'max_turns': {
          'type': 'integer',
          'title': 'Model calls per turn',
          'description': 'The agent stops and reports after this many steps.',
          'minimum': 1,
          'maximum': 500,
          'default': 60,
        },
        'unattended_max_turns': {
          'type': 'integer',
          'title': 'Model calls per routine',
          'description': 'The same limit for routines and subagents.',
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
              'manual asks you, smart lets a second model approve what is '
              'harmless, off never asks.',
          'enum': ['manual', 'smart', 'off'],
          'default': 'manual',
        },
        'timeout': {
          'type': 'integer',
          'title': 'Time to answer',
          'description': 'Seconds until an unanswered request is denied.',
          'minimum': 10,
          'maximum': 86400,
          'default': 300,
        },
        'tools': {
          'type': 'object',
          'title': 'Rules by tool',
          'description': 'Tool name or pattern, such as mcp-*.',
          'additionalProperties': {
            'type': 'string',
            'enum': ['allow', 'ask', 'deny'],
          },
          'default': <String, Object?>{},
        },
        'deny': {
          'type': 'array',
          'title': 'Forbidden commands',
          'description': 'Patterns of commands that never run.',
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
              'Shortens the older part before the context window is full.',
          'default': true,
        },
        'threshold': {
          'type': 'number',
          'title': 'When to summarize',
          'description': 'Share of the context window, from 0.1 to 0.95.',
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
          'description': 'Puts MEMORY.md into every new conversation.',
          'default': true,
        },
        'user_profile_enabled': {
          'type': 'boolean',
          'title': 'What it knows about you',
          'description': 'Puts USER.md into every new conversation.',
          'default': true,
        },
        'memory_char_limit': {
          'type': 'integer',
          'title': 'Size of the notes',
          'description': 'Characters. Every message carries them.',
          'minimum': 200,
          'maximum': 20000,
          'default': 2200,
        },
        'user_char_limit': {
          'type': 'integer',
          'title': 'Size of your profile',
          'description': 'Characters. Every message carries them.',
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
          'description': 'More of them wait for their turn.',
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
          'description': 'What web_search asks.',
          'default': 'auto',
        },
        'searxng_url': {
          'type': 'string',
          'title': 'Address of SearXNG',
          'description': 'Your own search server, for web_search.',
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
          'description': 'Turns all scheduled jobs on or off.',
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
            'description': 'Turning it off keeps the settings.',
          },
          'agents': {
            'type': 'array',
            'title': 'Agents that may use it',
            'description':
                'Ids of agents. Without this setting all of them may.',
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
            'description': 'Turning it off keeps the settings.',
          },
          'agent': {
            'type': 'string',
            'title': 'Agent',
            'description':
                'Id of the agent that answers. Without one, the default agent '
                'does.',
          },
          'dm_policy': {
            'type': 'string',
            'title': 'Direct messages',
            'description':
                'ask lets you decide about each new sender, allowlist answers '
                'only the senders you listed, off answers nobody.',
            'enum': ['ask', 'allowlist', 'off'],
          },
          'allow_from': {
            ..._senders,
            'title': 'People who may write',
            'description': 'Ids of senders on this channel.',
          },
          'owners': {
            ..._senders,
            'title': 'Your own accounts',
            'description':
                'Ids of senders that are you. Only they can approve actions '
                'from a chat.',
          },
          'groups': {
            'type': 'object',
            'title': 'Groups',
            'description':
                'Groups the agent reads, by chat id. It ignores all others.',
            'additionalProperties': {
              'type': 'object',
              'properties': {
                'enabled': {
                  'type': 'boolean',
                  'title': 'Enabled',
                  'description': 'Turning it off keeps the settings.',
                },
                'require_mention': {
                  'type': 'boolean',
                  'title': 'Only when addressed',
                  'description':
                      'The agent reads only messages that mention or answer '
                      'it. This is so unless you turn it off.',
                },
                'allow_from': {
                  ..._senders,
                  'title': 'People who may write',
                  'description':
                      'Ids of senders in this group. Empty means everybody in '
                      'it.',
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
            'description': 'Says in the chat what the agent is doing.',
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
              'Traffic on the local network is not encrypted. Clients always '
              'have to sign in.',
          'default': false,
        },
        'port': {
          ..._port,
          'title': 'Port',
          'description': 'For Hermes clients.',
          'default': 9120,
        },
        'openclaw_port': {
          ..._port,
          'title': 'Port for OpenClaw clients',
          'description': 'Clients expect 18789.',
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
              'Origins such as https://chat.example.com. Pages from elsewhere '
              'are refused.',
          'items': {'type': 'string'},
          'default': <Object?>[],
        },
        'peer_api': {
          'type': 'boolean',
          'title': 'API server for other agents',
          'description':
              'Lets programs talk to the agent like to an OpenAI server.',
          'default': false,
        },
        'peer_api_port': {
          ..._port,
          'title': 'Port of the API server',
          'description': 'Clients expect 8642.',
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
          'title': 'Availability',
          'description':
              'auto, or one of the modes of the phone: open, always, charging.',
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
