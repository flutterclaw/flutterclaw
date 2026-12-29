/// The permissions the bot token needs.
const slackBotScopes = [
  'app_mentions:read',
  'channels:history',
  'chat:write',
  'commands',
  'files:read',
  'files:write',
  'groups:history',
  'im:history',
  'mpim:history',
  'users:read',
];

/// The whole Slack app, for "Create New App > From a manifest": scopes, events,
/// Socket Mode, buttons, direct messages and the `/claw` command.
///
/// It also asks for `reactions:write`, for the mark that a message was seen and for
/// the reactions of the agent. An app without it works, so it is not among [slackBotScopes].
const slackAppManifest = '''
{
  "display_information": {
    "name": "FlutterClaw",
    "description": "Your agent, running on your phone"
  },
  "features": {
    "app_home": {
      "home_tab_enabled": false,
      "messages_tab_enabled": true,
      "messages_tab_read_only_enabled": false
    },
    "bot_user": {
      "display_name": "FlutterClaw",
      "always_online": false
    },
    "slash_commands": [
      {
        "command": "/claw",
        "description": "Talk to your agent or run one of its commands",
        "usage_hint": "[command or message]",
        "should_escape": false
      }
    ]
  },
  "oauth_config": {
    "scopes": {
      "bot": [
        "app_mentions:read",
        "channels:history",
        "chat:write",
        "commands",
        "files:read",
        "files:write",
        "groups:history",
        "im:history",
        "mpim:history",
        "reactions:write",
        "users:read"
      ]
    }
  },
  "settings": {
    "event_subscriptions": {
      "bot_events": [
        "app_mention",
        "message.channels",
        "message.groups",
        "message.im",
        "message.mpim"
      ]
    },
    "interactivity": {
      "is_enabled": true
    },
    "org_deploy_enabled": false,
    "socket_mode_enabled": true,
    "token_rotation_enabled": false
  }
}
''';
