# l10n es (pilot): notes on the English source
Glossary for all languages: /tmp/claude-0/s/995877524076/scratchpad/l10n/glossary.md

## 1. Unclear, ambiguous, wrong, inconsistent
Format: key | English | problem | proposal
- agentsHueCoral, agentsHueTangerine, … and welcomeColorCoral, … | "Red" / "Coral", "Orange" / "Tangerine", "Yellow" / "Lime", "Teal" / "Lagoon" | the same ten colors have two sets of names | keep one set (the plain names of agentsHue*) and use it on both pages
- servicesSearchTryText | Searches once for the word “weather” | the code really searches for "weather" in every language, so a translated word is untrue | search for a translated word, or description: "keep “weather”, this word is searched for"
- accountsAtHome | Runs at home | header of the group with Ollama and "Your own server"; reads like a sentence | "On your own computer"; @: "Header above model programs on the user's own computers"
- accountsBySignIn | Sign in with your browser | header, not a button (sibling "With a key") | "With your browser"; @: "Header above companies to which the user signs in in the browser"
- "AI provider" (chat, routines, welcome, phrases) against "company" (accounts, inbox, settings) | two words for one thing | choose one; "company" also reads badly for Ollama or the user's own server ("{company} has a problem of its own")
- settingsNotifyNeedsYou, agentsWaiting, talkWaits, channelsNeedsYou, inboxNeedsYou | Needs you | subject differs: one agent, several agents, a stranger. Many languages need singular and plural | @ on each: "one agent waits" / "header, several things wait" / "a person waits to be let in"
- channelsNeedsYou, channelsWaiting | no description on the first; what waits is a person or a group, not an agent | "Waiting for you" for both, or @
- abilityOff, abilityOn | Off / On | next to "Ask": the answer to "may agents use this?", not a machine that is switched on | @: "Agents may use it without asking" and "Agents may not use it"
- lendingToUsesNote | What is off isn’t even offered. | must quote the same word as abilityOff | @: "off is the choice abilityOff"
- chatOther | Other | agrees with "answer" | @ exists; add "agrees with 'answer'"
- chatNew | New | "Above the first message": the messages below it are many | "New messages"
- chatEnd, chatStop, talkCode … fine; chatMuted | Muted | whether the microphone or the sound is off | @: "The microphone is off"; so chatMute / chatUnmute
- chatSpeaking / chatListening | Speaking / Listening | the agent speaks, or the app listens to the user | @ on both
- settingsVoiceSpeaking / settingsVoiceListening | described as headings; same words as chat states | fine with the present @
- chatSteer, chatSteerNow | Steer | hardly translatable; people do not know it as a word for this | "Tell it now" / "Send now, while it works"
- chatSoFar | Waiting for you | =0 means something else than one/other | separate key
- chatRewound | Went back to an earlier message | who? | @: "Mark in the chat: the user went back, later messages are gone"
- chatsNowOnMachine | description names a card title, fine
- chatsBySource / chatsAnySource / chatsFromApp | Started / Anywhere / From apps | read together: "Started: from apps"; participle must agree with "chat" | "Where it started" / "Anywhere" / "In apps"
- inboxSenderWrote | They wrote | label before a quotation, one person | "Message"
- inboxMayApprove, inboxPowers* | "It can …" is a program | fine
- inboxQuiet | Nothing needs you | literally sad in Spanish ("nobody needs you") | "All caught up"-like wording: @: "Friendly: there is nothing to do"
- lendingUse | Access (key says Use) | @: "Label of the choice Off, Ask, On"
- lendingWho | Whose agents | screen-reader or header? | @
- lendingSummaryBoth | After asking · {count} without | cannot be understood without its neighbors | "Some ask, {count} don’t ask"
- lendingReset, settingsAdvancedReset, settingsAdvancedDefault | standard | elsewhere the same thing is "default" | "Reset to default", "Default: {value}"
- machinesCheckOk | Done | state of a check: "OK" | "OK"
- machinesDetail | Reported: {detail} | who reports | "Details: {detail}" as in channelsDetails
- machinesTrouble "Needs a look", channelsAttention "Needs attention", agentsSkillsLook "Needs a look" | two phrases for one state | one phrase
- machinesCheck* mix sentences and "Encrypted, or in a private network" | make all sentences: "The connection is safe"
- phoneAgentAllow "Open the door for agents.", phoneAgentShut, phoneAgentOpening | a metaphor for a port | "Let other agents in", "Other agents can’t connect"
- phoneMovingIn "Moving in", welcomeMoving "Moving your agents over", settingsStorageOldMove "Bring them over" | three metaphors for one thing | "Taking over your old data"
- phoneTerminalWhat, phoneMakeCommand | line | a line of text to paste; "line" alone is ambiguous | "command"
- phoneTerminalMay, phoneSetupCodeWhy | "answer their requests" | whose | "allow what they ask for"
- phoneMcpAddress / phoneAddressLabel / phoneAddress; phoneKeyLabel / machinesKey / servicesSearchKey | many keys with the same text | fine, but translators must keep them equal
- routinesDaysToo | On | a preposition as a label | "On these days"
- routinesEvery | Every | gender/case agrees with the number and the unit below | @ says "every 3 days"; add: "3 and days stand in other rows"
- routinesRunNew | New | @ add "agrees with 'result'"
- routinesChanged | Last changed by | @ fine; with a name in the next column, not after a space
- routinesMayFooter | "Nobody is there to say yes" | idiom | "While it runs, nobody can give permission."
- routinesDue | Due now | @ fine
- settingsMachinesCount | =1 "This phone", other "{count} machines" | fine, unusual
- settingsReportIssue | Open the issue tracker | GitHub word, too technical | "Report on GitHub"
- settingsHelpNotice* / settingsStorage / welcomeMovedOld | "under Settings, Storage" | the page is called "Storage and backup"; phoneWithoutOldText too | use the whole name. The same: machinesFindPhoneOpen names pages in the text, they must be copied from settingsThisPhone and phoneWho
- settingsUsageEmpty, chatContinue, chatBranch, chatContinueHere | same English, two keys | fine
- agentsType* (All-rounder, Tinkerer …) | words for persons, gendered in many languages | @: "a kind of work is better than a person: Research, Teaching"
- agentsRuleForbids / Asks / Allows | the subject is a rule | @ is good
- phrases "Due now:", "List now:" | "now" = as it is before the change, elsewhere "until now" | "Due, until now: {time}", "List, until now: {name}"
- phrases "Notes" | title of a set of notes in /memory, and the memory of the agent; fine
- phrases "Settings" | note says "commands that change something" good
- phrases "Two letters, such as de." | example of a language is German | "such as en"
- phrases "With sound", "(set)", "all", "Failed" | agree with an unseen noun | notes good
- phrases "Info" | fine
- trouble / accounts "read along" ("others could read along") | Germanism, means intercept | "others could read what you send"
- "at once" is used for "immediately" and for "at the same time" (agentsEffortNoneMore, chatFailStepsMore, troubleBusy) | "right away" for the first
- "goes on", "is over", "Take back", "Take it over" | used a lot, each time with another meaning | @ where they are buttons (agentsRuleRemove has one)

## 2. Glued texts, grammar that breaks
- accountsDefaultPlan, accountsPlanTitle | "Your {company} is used up" with company = "ChatGPT plan" | the name of a plan put after "your"; breaks everywhere (gender, English noun). Spanish had to say "{company}: plan agotado" | "The limit of {company} is reached for now"
- when.arb | whenYesterday, whenToday, whenDayAt are put after a colon and inside sentences ("Last used: Yesterday, 14:02", "deleted {date}"), with a capital letter | they stand alone too, so capitals are needed there. Say in @ that they are both; and weekdays from intl are lowercase in Spanish at the start of a line ("lunes, 9:00"): the code should capitalize what begins a line
- routinesDaily, routinesWorkdays, routinesWeekends, routinesEveryWeekday, routinesOnDays, routinesMonthly…, routinesYearly | "at {times}" | the preposition depends on the hour ("a la 1:00", "a las 2:00"); times may be a list | @: "times may be one time or a list; put a comma if the preposition depends on it"
- routinesEveryWeekday | Every {day} | gender of the weekday (pl, ru, pt: "todo sábado" / "toda segunda") | a select on the weekday, or @ to write "{day}, {times}"
- routinesAlso + routinesOnWorkdays/OnNamedDays/OnMonthDays/OnDate/InMonths, routinesBetween, routinesInZone | glued in up to four layers | acceptable with commas; month names after "in" need a case (ru, pl, cs): pass a month form or use a colon
- routinesOnMonthDays | on day {days} of the month | days may be several | "on days"
- routinesProblemTimes | at {first} and at {second} | same preposition problem
- routinesListLast, routinesListMore | own list format; "y" becomes "e" before i- in Spanish and lists differ in ar, zh, ja | use the list format of intl/CLDR if there is one
- askCoversAlways, askCoversChat | {what} is a phrase from phrases/*.json or English from another machine | form must be the same as in "“Always” also allows"; say so in @
- askTo, askNobody | "To {names}" + "an unknown recipient" | nominative is put after a preposition | separate key "To an unknown recipient"
- appThisPhoneWithin | this phone | used for {machine}: "{machine} isn’t connected" (start of a sentence), "on {machine}", "deleted from {machine}" | cases differ in de, pl, ru, tr …; and it would be small at the start | separate texts for this phone, or @: list the prepositions
- inboxTitleBy | {outcome}: {title} | fine with a colon
- chatDoingMore | {what}, and one more thing | {what} is a text of deed*Now; fine
- deed*Ask | {agent} wants to … | user-chosen name: fine without agreement, but deedAskForPhotoAsk "wants you to" changes the construction
- deedToolNow/Done/Ask | Using {tool} | object case of an unknown name | quotation marks around {tool} would help
- lendingAllowTitle, lendingOnTitle | Allow access to {ability}? | ability is capitalized and needs article and case ("al calendario") | "{ability}: allow access?" or a select
- phrases "{name}: off", "{name}: not available" | agrees with the set of tools | note exists
- phrases "Changed: {names}", "Removed: {name}", "Created: {name}" | the thing is a file, a routine or a skill | note says "the thing"; add "of any gender"
- phrases "Every {length}" | {length} is "2 h"; needs plural or gender ("every 1 h") | fine if short units stay
- phrases "Paused, because it was interrupted" … | routine as subject | note: "about a routine"
- phrases "{method} requests to {host}", "{status} from {host}" | fine
- searchNotNow, searchTitlesOnly | {machines} can’t … | verb number depends on one or several names | give the count, or "Can’t be searched right now: {machines}"
- channelsMeText | {name} on {messenger} becomes an owner | gendered noun for a person | "This account becomes the owner of your agent"
- agentsSkillInstalls | {count} is only for the plural, {number} is shown | good pattern, measureTokens too
- searchCountMore | only `other` | Spanish check wanted `one` as well, harmless
- lendingContactField, lendingMetric | other{{field}} shows the raw name | fine
- plurals with =1 instead of one (settingsMachinesCount, lendingSummaryOn, noticeServiceClients, bootWaiting) | in ru/uk/pl `one` is also 21: write both | mention in @ or use one everywhere

## 3. Seen on screen (Spanish, 360 points wide)
Pictures: l10n_es/tree/build/shots (1249, first round). No overflow was reported.
- Only page title that was cut: phoneWho ("Who can use this phone") on Android. Titles longer than about 24 letters are cut there. Spanish now says "Quién tiene acceso". Limit for titles: 24 letters
- Lists show one line and cut the rest: inbox updates (about 30 letters with a name in them), last line of a chat
- agents, "When it asks", rules for all agents: a rule for a tool is shown with the text deed…Now ("Searching the web" / "Buscando en la web": "Never allowed"). It reads as if it happened now. A noun is needed
- Numbers: `Words.localeName` is only "es", so Mexico sees the formats of Spain: "2,31 $", "14,7 MB" instead of "$2.31", "14.7 MB". The region of the phone is needed for NumberFormat (lib/words/measures.dart). The same for pt/pt-BR and zh
- Settings, Advanced: names and explanations of the settings of Hermes ("Default model", "Rules by tool") are English on the page although phrases/es.json has them; pictures were taken with the test world, so check on a phone
- accountsMemoryThousands "32K tokens" next to "48,2 mil tokens" (NumberFormat.compact): two ways to write thousands
- A line can break after the slash of "/newbot" (channelsTelegramCreateText); Spanish moved the word

## 4. Second and third round
- The revised and the final English are translated: all texts and phrases read again from start to end, permission cards first.
- The 123 keys of lib/words/old.json for es were read against the new English; the few that needed it were changed, the "es" list is empty.
- "Never ask" is "No preguntar nunca" now (was "No preguntar", softer than the English)
- New pages (group in a messenger, helper, storage, web search) seen at 360 points: nothing cut
- phoneLinuxNotHere / phoneLinuxCannot (page Linux without support) | FcEmpty inside SliverFillRemaining overflowed by 18-27 pixels with 200 % text | Spanish was shortened. Longer languages will meet it: the page should scroll
- phoneHelper page uses channelsConnected ("State of a messenger") for a device | wrong gender ("Conectada") | use linkConnected or a key of its own
- settingsStorageOldKeep: day may be "Friday" or "12 Mar" | needs an article in Spanish | Spanish uses a colon
