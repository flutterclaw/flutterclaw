# channels-discord-slack progress: COMPLETE
## Done
- lib/src/{discord,slack} and test/{discord,slack}; 148 tests pass, analyze clean, format clean.
## Decisions
- Shared markdown splitter: lib/src/discord/markdown_split.dart (slack imports it).
- Discord ChatRef: id = parent channel, threadId = thread. Slack: threadId = thread_ts.
- Slack event id "channel:ts"; ack only after receive, in-flight map.
- Slack preview = chat.postMessage + chat.update (startStream needs thread_ts).
## Open (reported)
- lib/fc_channels.dart does not export slackAppManifest (not my file).
- Nothing tested against the real services.
