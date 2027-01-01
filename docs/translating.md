# Translating FlutterClaw

The app speaks English and nineteen other languages. The translations were made by AI and read a second time by AI, not by
native speakers: a correction from somebody who grew up with the language is worth a lot, also a single word.

Agents live on a phone or on a computer and do things for a person: write, search, remind, use the camera. The user is not an
engineer. Write what a friendly, precise person would say: short words, no idioms, no exclamation marks, no "please".

## Where texts are

| Place | What stands there |
|---|---|
| `lib/words/parts/<area>.arb` → `lib/words/parts/<language>/<area>.arb` | The app. The `@` description says where a text is shown and what its values are |
| `lib/words/phrases/en.json` → `lib/words/phrases/<language>.json` | What agents, commands and messengers say. The English sentence is the key, its value is a note for you |
| `android/app/src/{main,full}/res/values-<language>`, `packages/fc_native/android/src/main/res/values-<language>` | Names of notification channels, widgets and services on Android |
| `ios/Runner/InfoPlist.xcstrings`, `ios/Strings/Localizable.xcstrings`, `ios/Runner/<language>.lproj/AppShortcuts.strings` | Why the app asks for a permission, widgets, and what one says to Siri on iOS |

```bash
dart run tool/words.dart             # puts the texts together
dart run tool/words.dart --check de  # what is missing in German, and what is older than its English text
scripts/ci/language-pictures.sh de   # pictures of every page in build/shots/de, and a list of the texts that are cut off
```

`lib/words/old.json` lists translations whose English text has changed since. When one is still right, take it out of the list.

## How it speaks

**Who speaks.** The app speaks to the user: "you", informal and polite (Spanish: *tú*). It never calls itself "we". Other voices, as
their description says: the user speaks to the agent (`chatIdea…Said`, `inboxSignInNotMe`); the agent speaks to the user
(`talkNeedsYou`, `welcome…Hello`, phrases with "I"); instructions to an agent (`…Soul`): address the agent, keep `{name}` and the
dashes. An agent is "it": its name and gender are the user's choice, so avoid words that agree with it.

**Permission cards.** People decide with these texts what an agent may do. Say exactly what the English says: not softer, not
shorter. Keep "without asking", "never", "can't be undone", "exactly these steps", and who gets the data. What is allowed for good
("adding contacts", "running commands in the sandbox") stands in a list and inside `askCoversAlways` and `askCoversChat`: choose
one form (Spanish: infinitive) and use it in all of them.

**Must be equal.**

- Names of pages and buttons in quotation marks are those of the app: "Storage and backup" is `settingsStorage`, "Who has
  access" is `phoneWho` and `serverWho`. Use the quotation marks of your language. Names in other programs ("Add machine", "Scan QR") stay English.
- `chatAllowOnce` and `chatDontAllow` = the phrases "Allow once" and "Don't allow"; the phrase "Always" is short for `askAlways`.
  `lendingMetric` = the phrases for health data.
- Words of commands and settings stay as they are: /approve, always, smart, off, auto, gateway.port, names of files.

**Length.** Buttons have one to three words. Tabs (`appChats`, `appConnect`, `appRoutines`, `appAgents`) have one short word.
Everything else may wrap.

**`deed.arb`.** `…Now`: what happens now ("Reading a file"). `…Done`: what the agent did ("Read a file"). `…Ask`: "{agent} wants to …".

## Values and plurals

- Never translate or drop a `{value}`; you may move it. Do not glue an article, a preposition that changes, or an ending to it.
- `{agent}` = an agent; `{machine}` = a computer or phone where agents live; `{company}`, `{provider}` = an AI provider or a search
  service; `{messenger}` = Telegram and others; `{service}`, `{model}` = what they say; `{who}` = a person or a device. What `{name}`
  is, its description says. Any name can stand there. If a case ending is needed, let the name stand alone or put a word before it
  ("the agent {name}"). If a verb or adjective would have to agree with it, use a colon ("Deleted: {name}").
- `{machine}` is "this phone" (`appThisPhoneWithin`) only after "on"; the description of that key lists the texts. Elsewhere it is
  another machine.
- `{when}`, `{time}`, `{times}`, `{days}` are ready ("tomorrow, 9:00", "9:00 and 18:00"). If your language needs another preposition for
  some hours or days, use a comma: "Todos los días, 9:00".
- `when.arb` is written as inside a sentence, with a small letter; the code makes it large where a line begins. So are weekdays and
  schedules.
- `routinesMonthDay` is one day of the month with what your language writes at each number ("1.", "1日", "1er"). It fills `{day}` and
  `{days}` of `routinesMonthly`, `routinesMonthlyDays` and `routinesOnMonthDays`, so do not write it there again.
- After a colon the name or list may be singular or plural: use a form that fits both ("Changed: {names}").
- Give every plural form your language has (Russian, Ukrainian, Polish: one, few, many, other; Arabic: six; Japanese, Chinese, Korean:
  only other). `one` can also mean 21 or 0 in some languages: write `{count}` there instead of 1. Never use `=1` together with
  `one`: the tool refuses it, because Flutter loses one of them. Where 1 has a text of its own there are two keys
  (`routinesEveryDay` and `routinesEveryDays`, `accountsSwappedOne` and `accountsSwapped`).

## One word for one thing

Say the same word everywhere, in the parts and in the phrases. The second column is what the word means in this app, not in
general. What your language calls it already is in its files; the Spanish word is an example.

| English | Meaning in this app | Spanish |
|---|---|---|
| agent | An AI assistant with a name, a color, a memory and tools. The user picks its name, so its gender is unknown: avoid adjectives and participles that must agree with it | agente |
| chat | One written or spoken conversation with an agent. Never "session" | chat |
| machine | Where agents live: this phone, a computer, a server, another phone. A thing, not a robot. Needs a word that covers a phone and a server | dispositivo |
| Connect (`appConnect`) | Tab where messengers, email and other services are connected with the agents. The same verb as on the buttons that do it; one word that fits below an icon | Conectar |
| Server | Technical page about this phone as the place where agents live and answer. The usual word for a computer that serves others | Servidor |
| This phone | The name of the phone in the list of machines; `appThisPhoneWithin` is the same inside a sentence | Este teléfono / este teléfono |
| computer | A Mac or PC, always somebody's own. Not the Spanish “equipo”, which is a team as well | computadora |
| device | Any phone, tablet or browser that connects, or lends its camera and so on. Not a synonym of machine; in Spanish the same word, so say what it does where both stand together | dispositivo |
| routine | Something an agent does by itself at set times. Never "task", "job" or "cron" | rutina |
| run (noun) | One time that a routine did its work | ejecución |
| skill | Written instructions for something special that an agent can follow; can be installed and turned off | habilidad |
| tool | One thing an agent can do, such as reading a page. Technical but shown | herramienta |
| memory | What an agent remembers about the user, and its own notes | memoria |
| personality | The text that says who the agent is; name of a page | personalidad |
| model | The AI language model that does the thinking | modelo |
| AI provider | The company whose models are used (OpenAI, Anthropic …), or the user's own server. The placeholder `{company}` is its name | proveedor de IA |
| account | The connection to such an AI provider, by key or by sign-in | cuenta |
| API key / key | The secret text that gives access to an account, a service, or this phone. Not a password and not a key of a keyboard | clave de API / clave |
| credit | Prepaid money at an AI provider. "No credit left" = it is used up; "Add credit" = pay in more | saldo |
| plan | A paid subscription such as "ChatGPT plan"; elsewhere the to-do list of an agent | plan |
| fallback model | The model that answers when the first one does not. Do not use a word that also means backup | modelo alternativo |
| default | What counts when nobody chose anything else: default model, default agent, "Reset to default". Not "standard", not "usual" | predeterminado |
| Model of the agent | Choice for a chat or a routine: no model of its own, it uses the one its agent has | modelo del agente |
| token | The unit in which models count text; also a secret text of Telegram, Slack and others. Kept in both senses | token |
| thinking / reasoning | How long a model thinks before it answers. A setting (noun), and as "Thinking" also what it does right now (verb) | razonamiento / pensando |
| connect | Make an account, a machine, a messenger or a service usable here. "Add" is only for keys, models, files and a service that is given by its address | conectar |
| messenger | An app such as Telegram or Signal through which people write to an agent. Not a person | app de mensajería; page: Mensajería |
| service | Something on the internet whose tools agents use (an MCP server) | servicio |
| Connectors (`servicesTitle`) | The page with all services that can be connected, and its name everywhere. One of them is called a service | Conectores |
| Inbox | Page with what waits for the user, and with news. Not email | Bandeja |
| needs you | An agent waits for an answer or permission. The most important words of the app; short, friendly, not alarming | te necesita / te necesitan |
| waiting for you | A person, a group or a thing in a list waits, not an agent | te espera |
| Needs attention | Something is wrong and stays wrong until the user looks at it: a machine, a messenger, a skill, a routine. Not "needs you" | requiere atención |
| Updates | In the inbox: results and problems nobody has to answer. Not software updates | Novedades |
| Allow once / Don't allow / Always allow / Never allow | The answers on a permission card. Take the words of the permission dialogs of your system | Permitir una vez / No permitir / Permitir siempre |
| allow / permission | What the user gives an agent, a person or an app. "Approve" is only left in words of commands (/approve) | permitir / permiso |
| accept | A machine or a phone lets another one in. Not the same as allowing an agent something | aceptar |
| ask | An agent asks the user for permission before it acts. In "Ask {agent} anything" the user asks a question | preguntar |
| lend | The user lets agents on other machines use parts of this phone (camera, calendar). It stays the user's | prestar |
| owner / people who may write | Owner: the user themselves in a messenger, who may give permission. Others may only write | propietario / personas |
| helper | Another agent that takes over part of a task. "Devices that help" are something else | ayudante |
| step | One thing an agent does during its work | paso |
| summarize | Replace old messages by a summary, so that the model has room again. The user can still read them | resumir |
| usage | How many tokens were used and what they cost | consumo |
| command | A line that is typed into a terminal, or a word with "/" in a chat | comando |
| sandbox | The closed Linux inside the app, in which agents run programs | entorno aislado |
| workspace | The folder with the files of an agent (also: a Slack workspace) | espacio de trabajo |
| sign in / signed out / sign-in | To log in to a company or machine; the state; the noun. Often what is "signed out" is the user: beware of gender | iniciar sesión / sesión cerrada / inicio de sesión |
| gateway | The part that lets other devices reach the agents. Only in the advanced settings and where OpenClaw says it | gateway |
| setup code | The code of OpenClaw for a new device. Keep the English word next to yours once, people look for it there | código de configuración ("setup code") |
| backup / trash | A file with everything; the place of deleted things for 30 days | copia de seguridad / papelera |
| restore | Get back what is in a backup or in the trash | restaurar |
| move | The data of the old version of the app goes into the new one. Also: a machine has a new address | traer (data) / cambiar dirección |
| secure storage | Where the phone keeps keys. Not "keychain" | almacenamiento seguro |
| turn on / turn off | Of a setting, a skill, a service. Not "enable" | activar / desactivar |
| picture / photo | Picture: any image. Photo: what a camera took | imagen / foto |
| turn into text | What happens to a recording. Not "write down" | transcribir |
| right away | Without waiting. "At the same time" is for things that happen together | de inmediato |
| settings | The page; for one single thing on it your language may need another word | configuración / opción, ajuste |

**Stays in English:** FlutterClaw, Hermes, OpenClaw, Linux, Tailscale and all products; everything in quotation marks or after
"Under …" that is a button of another program ("Add machine", Reset Token, Socket Mode, OAuth & Permissions, "Serve on Local
Network"); words of commands (/approve, always, smart, off, --preview) and of settings (gateway.port, auto, allowlist).
