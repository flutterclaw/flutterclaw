# Glossary for translators

Read `guide.md` first. Say the same word everywhere: in `parts/<language>/*.arb` and in
`phrases/<language>.json`. Column 2 is what the word means in this app, not in general.

| English | Meaning in this app | Spanish |
|---|---|---|
| agent | An AI assistant with a name, a color, a memory and tools. The user picks its name, so its gender is unknown: avoid adjectives and participles that must agree with it. English says "it" | agente |
| chat | One written or spoken conversation with an agent. Never "session" | chat |
| machine | Where agents live: this phone, a computer, a server, another phone. A thing, not a robot. Needs a word that covers a phone and a server | equipo |
| This phone | The name of the phone in the list of machines; `appThisPhoneWithin` is the same inside a sentence | Este teléfono / este teléfono |
| computer | A Mac or PC, always somebody's own. In Spanish the same word as machine, because the word for it differs by country | equipo |
| device | Any phone, tablet or browser that connects, or lends its camera and so on. Not a synonym of machine | dispositivo |
| routine | Something an agent does by itself at set times. Never "task", "job" or "cron" | rutina |
| run (noun) | One time that a routine did its work | ejecución |
| skill | Written instructions for something special that an agent can follow; can be installed and turned off | habilidad |
| tool | One thing an agent can do, such as reading a page. Technical but shown | herramienta |
| memory | What an agent remembers about the user, and its own notes. Also (`accountsMemory`) how much text a model can keep in mind: the same word on purpose | memoria |
| personality | The text that says who the agent is; name of a page | personalidad |
| model | The AI language model that does the thinking | modelo |
| AI provider | The company whose models are used (OpenAI, Anthropic …), or the user's own server. The placeholder `{company}` is its name. Never "company" | proveedor de IA |
| account | The connection to such an AI provider, by key or by sign-in | cuenta |
| API key / key | The secret text that gives access to an account, a service, or this phone. Not a password and not a key of a keyboard | clave de API / clave |
| credit | Prepaid money at an AI provider. "No credit left" = it is used up; "Add credit" = pay in more | saldo |
| plan | A paid subscription such as "ChatGPT plan"; elsewhere the to-do list of an agent | plan |
| fallback model | The model that answers when the first one does not. Do not use a word that also means backup | modelo alternativo |
| default | What counts when nobody chose anything else: default model, default agent, "Reset to default". Not "standard", not "usual" | predeterminado |
| Model of the agent | Choice for a chat or a routine: no model of its own, it uses the one its agent has | modelo del agente |
| token | The unit in which models count text; also a secret text of Telegram, Slack and others. Kept in both senses | token |
| thinking / reasoning | How long a model thinks before it answers. A setting (noun), and as "Thinking" also what it does right now (verb) | razonamiento / pensando |
| connect | Make an account, a machine, a messenger or a service usable here. "Add" is only for keys, models and files | conectar |
| messenger | An app such as Telegram, WhatsApp or Signal through which people write to an agent. Not a person | app de mensajería; page: Mensajería |
| service | Something on the internet whose tools agents use (an MCP server) | servicio |
| Inbox | Tab with what waits for the user, and with news. Not email | Bandeja |
| needs you | An agent waits for an answer or permission. The most important words of the app; short, friendly, not alarming | te necesita / te necesitan |
| waiting for you | A person, a group or a thing in a list waits, not an agent | te espera |
| Needs attention | Something is wrong and stays wrong until the user looks at it: a machine, a messenger, a skill, a routine. Not "needs you" | requiere atención |
| Updates | In the inbox: results and problems nobody has to answer. Not software updates | Novedades |
| Allow once / Don’t allow / Always allow / Never allow | The answers on a permission card. Take the words of the permission dialogs of your system | Permitir una vez / No permitir / Permitir siempre |
| allow / permission | What the user gives an agent, a person or an app. "Approve" is only left in words of commands (/approve) | permitir / permiso |
| accept | A machine or a phone lets another one in. Not the same as allowing an agent something | aceptar |
| ask | An agent asks the user for permission before it acts. In "Ask {agent} anything" the user asks a question | preguntar |
| lend | The user lets agents on other machines use parts of this phone (camera, calendar). It stays the user's | prestar |
| owner / people who may write | Owner: the user themselves in a messenger, who may give permission. Others may only write | propietario / personas |
| helper | Another agent that takes over part of a task. "Devices that help" are something else | ayudante |
| step | One thing an agent does during its work | paso |
| Tell it now | Button: the message reaches the agent while it is still working, without stopping it. The other choice is "Send when it’s done" | Decírselo ahora |
| summarize | Replace old messages by a summary, so that the model has room again. The user can still read them | resumir |
| usage | How many tokens were used and what they cost | consumo |
| command | A line that is typed into a terminal, or a word with "/" in a chat | comando |
| sandbox | The closed Linux inside the app, in which agents run programs | entorno aislado |
| workspace | The folder with the files of an agent (also: a Slack workspace) | espacio de trabajo |
| sign in / signed out / sign-in | To log in to a company or machine; the state; the noun. Often what is "signed out" is the user: beware of gender | iniciar sesión / sesión cerrada / inicio de sesión |
| gateway | The part that lets other devices reach the agents. Only in the advanced settings and where OpenClaw says it | gateway |
| setup code | The code of OpenClaw for a new device. Keep the English word next to yours once, people look for it there | código de configuración (“setup code”) |
| backup / trash | A file with everything; the place of deleted things for 30 days | copia de seguridad / papelera |
| restore | Get back what is in a backup or in the trash | restaurar |
| move | The data of the old version of the app goes into the new one. Also: a machine has a new address | traer (data) / cambiar dirección |
| secure storage | Where the phone keeps keys. Not "keychain" | almacenamiento seguro |
| turn on / turn off | Of a setting, a skill, a service. Not "enable" | activar / desactivar |
| picture / photo | Picture: any image. Photo: what a camera took | imagen / foto |
| turn into text | What happens to a recording. Not "write down" | transcribir |
| right away | Without waiting. "At the same time" is for things that happen together | de inmediato |
| settings | The page; for one single thing on it your language may need another word | configuración / opción, ajuste |

## Stay in English

FlutterClaw, Hermes, OpenClaw, Linux, Tailscale and all products; everything in quotation marks or after "Under …" that is a
button of another program (“Add machine”, Reset Token, Socket Mode, OAuth & Permissions, “Serve on Local Network”); words of
commands (/approve, always, smart, off, --preview) and of settings (gateway.port, auto, allowlist).
