Read /tmp/claude-0/s/995877524076/scratchpad/briefs/phone-common.md first; it says what this is about. Your key is "phone-tools".

First FakePhone (lib/testing.dart): a Phone in memory with calendars, reminders, contacts, samples and so on that a test can fill and inspect, settable permissions, obstacles, isOnScreen, a log of calls, and answers for everything the user would do. Tell the others in your progress file when it is there.

Then PhoneTools implements HostToolProvider (package:fc_runtime, lib/src/api/host.dart; HostToolAdapter in lib/src/tools/host_tool.dart shows how the runtime uses it: approval by risk, `actionRisks` by the argument `action`). One small class per tool, all behind one internal interface that phone-web uses as well; publish that interface in your progress file as soon as
it stands. The version 1 app had 60 tools for this; make it about 15 good ones with an `action` argument where several belong together. The audit with everything that was wrong with the old ones: /tmp/claude-0/s/995877524076/scratchpad/audit/fc-tools-services.md, sections 1 to 3; the old code is in /home/user/flutterclaw/lib/tools.
Hermes' tools for the same things (mobile_*) and their parameter names are a good model, because models have seen them: audit/hermes-device.md section 16.4.

| Tool | Toolset | Actions and remarks |
|---|---|---|
| calendar | personal | calendars, events (range or "next N days", text, calendars), create, update, delete. One occurrence of a repeated event at a time |
| reminders | personal | iOS only: list, create, update, complete, delete. On Android the tool is absent and the descriptions of others say that routines remind |
| contacts | personal | search, read, create, update |
| health | personal | summary (totals, averages, sleep, workouts per hour, day, week, month), log. See HealthSummary below |
| location | personal | where the phone is; approximate if that is all the user shares |
| activity | personal | steps and what the motion sensors remember |
| camera | camera | take (the user takes it), snap (by itself), scan (QR and barcodes), photos (newest of the library), pick (the user chooses). Pictures go into the workspace and to the model as MediaPart, scaled down |
| files_from_user | phone | the user chooses files, which are copied into the workspace |
| phone_status | phone | battery, network, storage, memory, model, time zone |
| clipboard | phone | read, write |
| share | phone | the sheet of the system, with text and files of the workspace |
| open | phone | a web address, an app by name, a settings page or an address in the map. Refuse schemes that can do harm (file, content, javascript, intent) |
| compose | phone | text, e-mail, call: the user sends it |
| alarm | phone | set, timer, list, cancel (the last two where the phone can) |
| notifications | phone | Android: list, open, dismiss, reply |
| media | phone | play a file or address, speak, pause, resume, next, previous, stop, volume |
| signal | phone | torch on and off, vibrate |
| run_shortcut | phone | iOS: a shortcut by its name, with input and result |
Risks: reading personal things is readPrivate; what the user finishes by hand is write; replies, opening web addresses and running shortcuts are outbound; deleting is control. Availability changes with permissions and with the screen: a permission that was not asked for yet does not make a tool unavailable, a denied one does, with a reason
that says how to change it. A tool that needs the screen says so (`needsForeground`), and when it is called while the app is not on the screen the result says so at once.
In the report list, for every tool of version 1 in your area, which tool and action replaces it or why nothing does, and what HostTool lacks (for example a way to limit "always allow" to one app or one shortcut).

HealthSummary (lib/src/tools/health/ or a neutral place both you and phone-lending can use; it is yours, phone-lending needs it: publish its signature early): turns totals, samples, sleep and workouts of a Phone into the summary Hermes promises to its models (HealthSummaryData in fc_hermes, lib/src/device_access/device_data.dart; read
audit/hermes-device.md 16.4): buckets by hour, day, week or month in local time, also across summer time changes; nights belong to the day they end on; several sources of the same night are not added up; null where nothing was measured.
