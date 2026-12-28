# words_en: the English of the app, and what was decided about the pilot's points
Tools of this work: scratchpad/words_en/ed.py (texts), ph.py (phrases), log.jsonl (every change, old and new).
A change of a phrase keeps the Spanish under the new English sentence. Texts whose English changed are in lib/words/old.json.

The list of the pilot, with the decision under each point (83 points).

## 1. Unclear, ambiguous, wrong, inconsistent
- agentsHueCoral, agentsHueTangerine, … and welcomeColorCoral, … | "Red" / "Coral", "Orange" / "Tangerine", "Yellow" / "Lime", "Teal" / "Lagoon" | the same ten colors have two sets of names | keep one set (the plain names of agentsHue*) and use it on both pages
  - **Done: only agentsHue* with plain names; welcomeColor* removed, the welcome uses the same**
- servicesSearchTryText | Searches once for the word “weather” | the code really searches for "weather" in every language, so a translated word is untrue | search for a translated word, or description: "keep “weather”, this word is searched for"
  - **Done: “{word}” comes from the new key servicesSearchTryWord, and that word is searched for**
- accountsAtHome | Runs at home | header of the group with Ollama and "Your own server"; reads like a sentence | "On your own computer"; @: "Header above model programs on the user's own computers"
  - **Done as proposed**
- accountsBySignIn | Sign in with your browser | header, not a button (sibling "With a key") | "With your browser"; @: "Header above companies to which the user signs in in the browser"
  - **Done as proposed**
- "AI provider" (chat, routines, welcome, phrases) against "company" (accounts, inbox, settings) | two words for one thing | choose one; "company" also reads badly for Ollama or the user's own server ("{company} has a problem of its own")
  - **Done: "AI provider" everywhere. The placeholder keeps its name {company}**
- settingsNotifyNeedsYou, agentsWaiting, talkWaits, channelsNeedsYou, inboxNeedsYou | Needs you | subject differs: one agent, several agents, a stranger. Many languages need singular and plural | @ on each: "one agent waits" / "header, several things wait" / "a person waits to be let in"
  - **Done: @ on each; for a stranger the text is "Waiting for you"**
- channelsNeedsYou, channelsWaiting | no description on the first; what waits is a person or a group, not an agent | "Waiting for you" for both, or @
  - **Done: "Waiting for you" for both**
- abilityOff, abilityOn | Off / On | next to "Ask": the answer to "may agents use this?", not a machine that is switched on | @: "Agents may use it without asking" and "Agents may not use it"
  - **Done: @**
- lendingToUsesNote | What is off isn’t even offered. | must quote the same word as abilityOff | @: "off is the choice abilityOff"
  - **Done: quotes “Off”, @ says so**
- chatOther | Other | agrees with "answer" | @ exists; add "agrees with 'answer'"
  - **Done: "Another answer"**
- chatNew | New | "Above the first message": the messages below it are many | "New messages"
  - **Done: "New messages"**
- chatEnd, chatStop, talkCode … fine; chatMuted | Muted | whether the microphone or the sound is off | @: "The microphone is off"; so chatMute / chatUnmute
  - **Done: @ says the microphone is off**
- chatSpeaking / chatListening | Speaking / Listening | the agent speaks, or the app listens to the user | @ on both
  - **Done: @**
- settingsVoiceSpeaking / settingsVoiceListening | described as headings; same words as chat states | fine with the present @
  - **Nothing to do**
- chatSteer, chatSteerNow | Steer | hardly translatable; people do not know it as a word for this | "Tell it now" / "Send now, while it works"
  - **Done: "Tell it now"; its counterpart is "Send when it’s done"**
- chatSoFar | Waiting for you | =0 means something else than one/other | separate key
  - **Done: new key chatWaitsForYou**
- chatRewound | Went back to an earlier message | who? | @: "Mark in the chat: the user went back, later messages are gone"
  - **Done: "You went back to an earlier message"**
- chatsNowOnMachine | description names a card title, fine
  - **Nothing to do**
- chatsBySource / chatsAnySource / chatsFromApp | Started / Anywhere / From apps | read together: "Started: from apps"; participle must agree with "chat" | "Where it started" / "Anywhere" / "In apps"
  - **Done: "Where it started", "Anywhere", "In apps", "In messengers", "In a terminal", "By routines and helpers"**
- inboxSenderWrote | They wrote | label before a quotation, one person | "Message"
  - **Done: "Message"**
- inboxMayApprove, inboxPowers* | "It can …" is a program | fine
  - **Nothing to do**
- inboxQuiet | Nothing needs you | literally sad in Spanish ("nobody needs you") | "All caught up"-like wording: @: "Friendly: there is nothing to do"
  - **Done: "Nothing to do"**
- lendingUse | Access (key says Use) | @: "Label of the choice Off, Ask, On"
  - **Done: @**
- lendingWho | Whose agents | screen-reader or header? | @
  - **Done: @**
- lendingSummaryBoth | After asking · {count} without | cannot be understood without its neighbors | "Some ask, {count} don’t ask"
  - **Done: "1 thing without asking, others after asking you"**
- lendingReset, settingsAdvancedReset, settingsAdvancedDefault | standard | elsewhere the same thing is "default" | "Reset to default", "Default: {value}"
  - **Done: "default"**
- machinesCheckOk | Done | state of a check: "OK" | "OK"
  - **Done: "OK"**
- machinesDetail | Reported: {detail} | who reports | "Details: {detail}" as in channelsDetails
  - **Done: "Details: {detail}"**
- machinesTrouble "Needs a look", channelsAttention "Needs attention", agentsSkillsLook "Needs a look" | two phrases for one state | one phrase
  - **Done: "Needs attention" for all**
- machinesCheck* mix sentences and "Encrypted, or in a private network" | make all sentences: "The connection is safe"
  - **Done: "The connection is safe"**
- phoneAgentAllow "Open the door for agents.", phoneAgentShut, phoneAgentOpening | a metaphor for a port | "Let other agents in", "Other agents can’t connect"
  - **Done: "Let other agents connect.", "Getting ready…", "Other agents can’t connect."**
- phoneMovingIn "Moving in", welcomeMoving "Moving your agents over", settingsStorageOldMove "Bring them over" | three metaphors for one thing | "Taking over your old data"
  - **Done with another word: old data is "moved" ("Moving your data"); "taking over" sounds like a loss of control. Backup and trash: "restore"**
- phoneTerminalWhat, phoneMakeCommand | line | a line of text to paste; "line" alone is ambiguous | "command"
  - **Done: "command"**
- phoneTerminalMay, phoneSetupCodeWhy | "answer their requests" | whose | "allow what they ask for"
  - **Done: "answer for you when they ask for permission"**
- phoneMcpAddress / phoneAddressLabel / phoneAddress; phoneKeyLabel / machinesKey / servicesSearchKey | many keys with the same text | fine, but translators must keep them equal
  - **Kept: one key for each control, because a language may need different words; @ on those that are unclear**
- routinesDaysToo | On | a preposition as a label | "On these days"
  - **Done: "On these days"**
- routinesEvery | Every | gender/case agrees with the number and the unit below | @ says "every 3 days"; add: "3 and days stand in other rows"
  - **Done: @**
- routinesRunNew | New | @ add "agrees with 'result'"
  - **Done: @**
- routinesChanged | Last changed by | @ fine; with a name in the next column, not after a space
  - **Done: @**
- routinesMayFooter | "Nobody is there to say yes" | idiom | "While it runs, nobody can give permission."
  - **Done: "While a routine runs, nobody can give permission."**
- routinesDue | Due now | @ fine
  - **Nothing to do**
- settingsMachinesCount | =1 "This phone", other "{count} machines" | fine, unusual
  - **Kept: `=1` is another text ("This phone"), @ says so**
- settingsReportIssue | Open the issue tracker | GitHub word, too technical | "Report on GitHub"
  - **Done: "Report on GitHub"**
- settingsHelpNotice* / settingsStorage / welcomeMovedOld | "under Settings, Storage" | the page is called "Storage and backup"; phoneWithoutOldText too | use the whole name. The same: machinesFindPhoneOpen names pages in the text, they must be copied from settingsThisPhone and phoneWho
  - **Done: whole names in quotation marks everywhere**
- settingsUsageEmpty, chatContinue, chatBranch, chatContinueHere | same English, two keys | fine
  - **Nothing to do**
- agentsType* (All-rounder, Tinkerer …) | words for persons, gendered in many languages | @: "a kind of work is better than a person: Research, Teaching"
  - **Done: kinds of work: Everyday help, Research, Planning, Writing, Learning, Building**
- agentsRuleForbids / Asks / Allows | the subject is a rule | @ is good
  - **Nothing to do**
- phrases "Due now:", "List now:" | "now" = as it is before the change, elsewhere "until now" | "Due, until now: {time}", "List, until now: {name}"
  - **Done as proposed**
- phrases "Notes" | title of a set of notes in /memory, and the memory of the agent; fine
  - **Nothing to do**
- phrases "Settings" | note says "commands that change something" good
  - **Nothing to do**
- phrases "Two letters, such as de." | example of a language is German | "such as en"
  - **Done: "such as en"**
- phrases "With sound", "(set)", "all", "Failed" | agree with an unseen noun | notes good
  - **Notes kept, "all" and "Failed" clearer**
- phrases "Info" | fine
  - **Nothing to do**
- trouble / accounts "read along" ("others could read along") | Germanism, means intercept | "others could read what you send"
  - **Done as proposed, everywhere**
- "at once" is used for "immediately" and for "at the same time" (agentsEffortNoneMore, chatFailStepsMore, troubleBusy) | "right away" for the first
  - **Done: "right away" or "at the same time"; "at once" is gone**
- "goes on", "is over", "Take back", "Take it over" | used a lot, each time with another meaning | @ where they are buttons (agentsRuleRemove has one)
  - **Done: "continue", "Move"; "Take back" only for permissions, with @**

## 2. Glued texts, grammar that breaks
- accountsDefaultPlan, accountsPlanTitle | "Your {company} is used up" with company = "ChatGPT plan" | the name of a plan put after "your"; breaks everywhere (gender, English noun). Spanish had to say "{company}: plan agotado" | "The limit of {company} is reached for now"
  - **Done: "{company} has reached its limit for now"**
- when.arb | whenYesterday, whenToday, whenDayAt are put after a colon and inside sentences ("Last used: Yesterday, 14:02", "deleted {date}"), with a capital letter | they stand alone too, so capitals are needed there. Say in @ that they are both; and weekdays from intl are lowercase in Spanish at the start of a line ("lunes, 9:00"): the code should capitalize what begins a line
  - **Done: small letters in the text; `When` makes the first letter large where a line begins, weekdays too; `When.within` after a colon**
- routinesDaily, routinesWorkdays, routinesWeekends, routinesEveryWeekday, routinesOnDays, routinesMonthly…, routinesYearly | "at {times}" | the preposition depends on the hour ("a la 1:00", "a las 2:00"); times may be a list | @: "times may be one time or a list; put a comma if the preposition depends on it"
  - **Done: @; the code makes the first letter of a schedule large**
- routinesEveryWeekday | Every {day} | gender of the weekday (pl, ru, pt: "todo sábado" / "toda segunda") | a select on the weekday, or @ to write "{day}, {times}"
  - **Done: @ offers "{day}, {times}"**
- routinesAlso + routinesOnWorkdays/OnNamedDays/OnMonthDays/OnDate/InMonths, routinesBetween, routinesInZone | glued in up to four layers | acceptable with commas; month names after "in" need a case (ru, pl, cs): pass a month form or use a colon
  - **Kept in layers with commas; @ says how to go around a case ending (leave the word for “in” out). A select of 12 months for four texts would cost every language 48 texts**
- routinesOnMonthDays | on day {days} of the month | days may be several | "on days"
  - **Done: plural with {count}**
- routinesProblemTimes | at {first} and at {second} | same preposition problem
  - **Done: rewritten, the times stand alone**
- routinesListLast, routinesListMore | own list format; "y" becomes "e" before i- in Spanish and lists differ in ar, zh, ja | use the list format of intl/CLDR if there is one
  - **Partly: appListLast and appListMore, used for every list through `words.list`. No list format of intl for all languages, and "y"/"e" is refused: no rule for one language in the code**
- askCoversAlways, askCoversChat | {what} is a phrase from phrases/*.json or English from another machine | form must be the same as in "“Always” also allows"; say so in @
  - **Done: @ and the notes of the phrases; two phrases got the form of the others**
- askTo, askNobody | "To {names}" + "an unknown recipient" | nominative is put after a preposition | separate key "To an unknown recipient"
  - **Done: both were unused and are gone**
- appThisPhoneWithin | this phone | used for {machine}: "{machine} isn’t connected" (start of a sentence), "on {machine}", "deleted from {machine}" | cases differ in de, pl, ru, tr …; and it would be small at the start | separate texts for this phone, or @: list the prepositions
  - **Done: only after "on"; texts with "of {machine}" became "on {machine}", and @ says so**
- inboxTitleBy | {outcome}: {title} | fine with a colon
  - **Nothing to do**
- chatDoingMore | {what}, and one more thing | {what} is a text of deed*Now; fine
  - **Nothing to do**
- deed*Ask | {agent} wants to … | user-chosen name: fine without agreement, but deedAskForPhotoAsk "wants you to" changes the construction
  - **Nothing to do**
- deedToolNow/Done/Ask | Using {tool} | object case of an unknown name | quotation marks around {tool} would help
  - **Done: quotation marks**
- lendingAllowTitle, lendingOnTitle | Allow access to {ability}? | ability is capitalized and needs article and case ("al calendario") | "{ability}: allow access?" or a select
  - **English kept, it is the natural question; @ offers "{ability}: allow access?"**
- phrases "{name}: off", "{name}: not available" | agrees with the set of tools | note exists
  - **Nothing to do**
- phrases "Changed: {names}", "Removed: {name}", "Created: {name}" | the thing is a file, a routine or a skill | note says "the thing"; add "of any gender"
  - **Done: notes**
- phrases "Every {length}" | {length} is "2 h"; needs plural or gender ("every 1 h") | fine if short units stay
  - **Done: note**
- phrases "Paused, because it was interrupted" … | routine as subject | note: "about a routine"
  - **Done: note**
- phrases "{method} requests to {host}", "{status} from {host}" | fine
  - **Changed: "sending {method} requests to {host}", the form of the other permissions**
- searchNotNow, searchTitlesOnly | {machines} can’t … | verb number depends on one or several names | give the count, or "Can’t be searched right now: {machines}"
  - **Done: names after a colon**
- channelsMeText | {name} on {messenger} becomes an owner | gendered noun for a person | "This account becomes the owner of your agent"
  - **Done: "This account becomes an owner"**
- agentsSkillInstalls | {count} is only for the plural, {number} is shown | good pattern, measureTokens too
  - **Nothing to do**
- searchCountMore | only `other` | Spanish check wanted `one` as well, harmless
  - **Nothing to do**
- lendingContactField, lendingMetric | other{{field}} shows the raw name | fine
  - **Nothing to do**
- plurals with =1 instead of one (settingsMachinesCount, lendingSummaryOn, noticeServiceClients, bootWaiting) | in ru/uk/pl `one` is also 21: write both | mention in @ or use one everywhere
  - **Done: `one` everywhere except settingsMachinesCount**

## Progress
READY 22:02 packages/{fc_phone,fc_runtime,fc_channels,fc_gateway}/{lib,test} (only the texts in say('…') and the tests that quote them), lib/words/phrases/en.json, docs/{configuration,connect,device-checks,messengers,models,privacy,tools}.md, docs/architecture/design.md. Tests of these packages that quote texts pass (980).
The app (lib/words, lib/features, test/) compiles for my part; its widget tests wait for a slot of heavy. READY follows.
The Spanish of 105 phrases with a new English sentence is missing in es.json: the pilot's run at 21:56 wrote its own copy back. The pilot is working through the new English now; old and new sentences are in words_en/log.jsonl (kind P).
READY 01:18 lib/words (all English texts, descriptions and notes are final; new texts of others up to 01:16 read and fixed), scratchpad/l10n/{glossary,guide}.md. Translators can start.
The widget tests that quote my texts have waited for a slot since 00:56 (a clean copy of the tree of 22:16); nothing of them has run yet. Result follows.

## Hints of the 18 translators (l10n/english-hints.md)
1. routinesEvery: **done**, "Interval"; the four units are plurals with {count}, all 20 languages written.
2. Day numbers: **done**, new key routinesMonthDay fills routinesMonthly, …MonthlyDays, …OnMonthDays, all languages written.
3. Forms for one without the number: **done another way.** Flutter's generator turns `=1` and `one` into the same argument and loses the first, so `=1` next to `one` never worked (ru, uk, and settingsMachinesCount in 10 languages). Seven new keys for exactly one: routinesEveryMinute/Hour/Day/Week/HourAt, accountsDisconnectAgent, accountsSwappedOne; settingsMachinesCount uses appThisPhone for one. tool/words.dart now refuses `=1` beside `one`.
4. agentsRulesOther: **done**, "Other rules", all languages written.
5. bootAsk, abilityAsk, agentsAbilitiesSome: **described**.
6. What {name} and the others are: **described** in every text that did not say it, and in guide.md.
7. Empty lines, spaces, "Up to {count} photos": **not changed**; the translations already avoid the plural. Described.
8. "this phone": **done**, seven places that never mean this phone, or do not say "on", no longer get the inner form; the keys that do are listed at appThisPhoneWithin.
9. Phrases with {name}: they have the colon in English already; the notes say not to agree with the name.
10. routinesEveryHoursAt, chatWaitsProviderUntil: **described**, other form allowed.
11. plan: **described**. 12. yesterday/tomorrow: **described**. 13. Now: **described**.
READY 02:07 lib/words (parts, phrases, old.json, arb, generated), tool/{words,plural_forms}.dart, test/tool/plural_forms_test.dart, docs/architecture/design.md (Words), lib/app/parts/lend_card.dart, lib/features/{accounts/{account_page,connected_page},lending/{lending_obstacle,lending_to_page,machine_lending},routines/{routine_header,schedule_words,when/interval_rows},settings/{attention_section,settings_page}}.dart, test/features/{accounts/add_account_test,routines/{words,editor,editor_when}_test}.dart, scratchpad/l10n/guide.md
