# Accounts and models

At the end, your agents think with a model of your choice, and they keep answering when that model fails.

## Connect an account

Open **Settings**, **AI account**, **Connect an account**.

| Company | How you connect |
|---|---|
| OpenRouter | Sign in with the browser, or a key |
| ChatGPT plan | Sign in with the browser |
| Nous Portal, Anthropic, OpenAI, Google Gemini, xAI, DeepSeek, Groq, Mistral, Ollama Cloud | A key |
| Apple Intelligence, Gemini Nano | Nothing to enter, see [below](#use-the-ai-of-your-phone) |
| Models on this phone | Nothing to enter, only a download, see [below](#download-a-model-to-your-phone) |
| Amazon Bedrock | A Bedrock API key, or an access key written as `ID:secret` |

**Get a key from …** opens the right page of the company. The key you paste stays in the secure storage of the phone
and is sent only to that company.

A restricted key of OpenAI needs the permission for chat completions or for the Responses API. The app uses the one it has.
Without the permission to list models, the app shows the models it knows, and you can
[type the name of another](#choose-models).

For Amazon Bedrock, **Region** says where the models of your AWS account are, such as `eu-central-1`. Left empty it
stays as it is, and a new account uses `us-east-1`. To change it, enter the key again with the new region.

Where a company also has a model that costs nothing, as OpenRouter does, the page that says that you are connected
offers **Use a free model**. It allows fewer messages a day, and whoever runs it may use what you write.

**Add another key** on the page of an account, under **Advanced** while there is only one, gives it one more for when the
first has reached its limit or does not have the model. Each key can have a name, and **Pause** leaves one out without
removing it. Below a key stands why it is resting and until when.

## On an almost empty battery and without internet

- At 10 % and below, without a charger, messages and routines are answered by a cheaper model while nobody waits in the app.
  It is one you have chosen somewhere, or one the app recommends of the same company, and it can do the same: use tools and
  see pictures. Turn this off under **Settings**, **Advanced** (`energy.cheaper_model`).
- Without internet, a model of [a computer of your own](#use-a-computer-of-your-own) takes over, if one is connected, can be
  reached and can use tools. Routines wait for the internet all the same, unless their agent uses such a model anyway.

The answer names the model and the reason below its text. Neither happens where you chose that no other model may
[ever answer](#when-a-model-does-not-answer).

## In mainland China

On a phone whose region is China mainland, and on an iPhone whose App Store account is Chinese, companies that have no
license there are not offered: the ChatGPT plan, OpenAI, Anthropic, Google Gemini, xAI and Amazon Bedrock. Their models
are also left out of what the others list, such as OpenRouter and Groq. An account you have already goes on working, a model
you chose stays chosen, and a server of your own is not touched.

## Use the AI of your phone

Many recent phones have an AI of their own. It is free, needs no account, and works without internet; your chats go to no AI provider.
Under **Connect an account**, **On this phone**, choose **Apple Intelligence** or **Gemini Nano**. If neither is there,
your phone does not offer one.

- **iPhone and iPad**: iOS 26 or later on a device with Apple Intelligence. Turn it on in the Settings app under **Apple Intelligence &
  Siri**; the system then downloads it by itself.
- **Android**: a phone whose maker includes Gemini Nano for other apps. If it is not there yet, **Download** gets it.

It is much smaller than the models of the companies:

- It makes more mistakes and remembers only the latest part of a long chat.
- It gets at most five tools, such as its memory, reminders, the calendar and web search. On some Android phones it can use none, and
  your agent only talks. The page says which it is.
- It cannot see pictures.
- Android lets it answer only while FlutterClaw is on the screen. For routines and messengers, give the agent another model.

When it cannot answer, no other model takes over by itself, because your words would then leave the phone. If you want that,
choose one [yourself](#when-a-model-does-not-answer).

## Download a model to your phone

A phone with enough memory can run an open model inside the app. That is free, needs no account, and works without internet once the
model is there; your chats go to no AI provider. Under **Connect an account**, **On this phone**, choose **Models on this
phone**. If it is not there, your phone does not have the memory.

| Model | Download | Memory of the phone | Good to know |
|---|---|---|---|
| Qwen3.5 4B | 2.4 GB | 12 GB | The cleverest of them |
| Qwen3.5 2B | 2 GB | 8 GB | The fastest of them |
| Gemma 4 E4B | 3.5 GB | 12 GB | Larger than E2B, about half as fast |
| Gemma 4 E2B | 2.5 GB | 8 GB | Remembers more of a chat |

- The models come from Hugging Face. A download that you stop, or that breaks off, goes on where it was. On the phone a model
  can take twice as much room as its download, because the phone prepares it for its graphics chip at the first answer. That one takes
  longer.
- The more memory your phone has, the more of a chat Gemma 4 E2B remembers: four times as much with 12 GB as with 8 GB. In a long
  chat the first word then takes longer.
- **Measure the speed** has the model write a few lines and says how many tokens it writes in a second.
- What is said above about the AI of the phone is true of these too: they are smaller than the models of the companies, get at most
  five tools, and no other model takes over by itself. Of them only Gemma sees pictures: the two newest JPEG or PNG ones you
  sent. They are experimental: they often get actions wrong, such as setting a reminder or searching the web.
- iOS lets one answer only while FlutterClaw is on the screen. On Android it also answers in the background.
- **Delete** gives the room back. No backup has the models.

## Use a computer of your own

Under **On your own computer**, choose **Ollama** or **Your own server** (LM Studio, or anything that speaks like OpenAI or
Anthropic). Enter the address of that computer, such as `http://192.168.1.20:11434/v1`. `localhost` means the
phone, where nothing runs.

The computer must listen to your network, not only to itself.

- Ollama: start it with `OLLAMA_HOST=0.0.0.0`. It uses port 11434.
- LM Studio: turn on serving on the local network. It uses port 1234.

Plain `http` is fine in your home network and in a private one such as Tailscale. Away from home, use
[Tailscale](connect.md#from-outside-your-home) and enter the Tailscale address of the computer. A server that you rent works
without `https` too, but others could then read your messages and the key on the way, and the app says so below the address.

The app recognizes Ollama, LM Studio and llama.cpp and asks them how much a model reads at a time and whether it can
see pictures. Where a server does not say, the app assumes 32,768 tokens. If yours loads a smaller window, long chats
lose their beginning without a word. Set the window on the server to at least that (for Ollama,
`OLLAMA_CONTEXT_LENGTH=32768`), or tell the app the right number on the page of the account.

Your computer has 15 minutes for the first word of an answer, because it loads the model and reads the whole chat first. If it goes to
sleep meanwhile, the app notices after about three minutes.

A small model may not be able to use tools. Then your agent can talk but not act, and says so when you ask for more.
Some servers take tools only when they are started for it, for example vLLM with `--enable-auto-tool-choice` and
`--tool-call-parser`.

A server from version 1 whose address had a password in it, or something behind a question mark, is not connected after the
update. Open it under **AI account** and tap **Connect**: its name and its address are filled in already. If the
server wants a key, it goes into its own field. The agents that used the server then use it again. **Remove** deletes it
together with its key.

## Choose models

- **For all agents**: under **AI account**, **Model in use**. Every agent uses it that has no model of its own. When you change it and
  some agents have one, the app names them and asks whether they shall use the new one too.
- **One agent**: open the agent, **Advanced**, **Model**, **A model of its own**.
- **One chat**: tap **Model and thinking** where you type.
- **Model for small tasks**: writes titles, summaries and reviews. Without one, the model of the agent does it. Set a
  cheap one under **Settings**, **Advanced** (`auxiliary.model`).

The list begins with the model in use, a few good ones, and those you used last. **All models** leads to the rest, by
account, and by maker where an account has many. The search looks through everything at once and takes `opus56` as well as
`Claude Opus 5.6`.

A price is **Free**, **$** (below $2.50), **$$** (below $7) or **$$$**, for a million tokens of which three quarters are read
and one quarter is written. The exact prices are behind the **i** in the list of all models. A
ChatGPT plan has no prices: the list says there which model uses the plan up faster.

A model that is not in the list, such as a new one, is used by its name: type it into the search of the list and tap
**Use … with …** below what was found. In a chat it is `/model openai/some-model --exact`. The app then knows neither its
price nor how much it can read, and assumes usual values, as with a server of your own.

Your own words can change how long the agent thinks over one answer: “think harder” or “ultrathink” for more, “don’t think”
for none, in all languages of the app. It counts when you write it in the app or in a messenger, not when others do. The
answer says so below its text.

The model list says what each model can do, for example **Sees pictures**, **Can’t use tools** or **Free**.

Some models cost little or nothing because their company keeps what you write and trains its models on it. Most have
“contributor” in their name. The list says **Trains on your chats** below them, the app never recommends or chooses one
by itself, and asks you before you use it. In a chat, `/model` asks as well.

## Pictures and voice notes

Some accounts can do more than chat. FlutterClaw takes the first one you connected, whatever model your agent thinks
with.

| Account | Writes down voice notes | Makes pictures |
|---|---|---|
| OpenAI, with a key | yes | yes |
| Google Gemini | yes | yes |
| OpenRouter | yes | yes |
| Groq, Mistral | yes | no |
| xAI | no | yes |

A ChatGPT plan can do neither: OpenAI
[leaves out pictures and recordings](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations)
when another app uses the plan. Connect OpenAI with a key for that, or another account.

To choose yourself, open **Settings**, **AI account**. The choices are under **Pictures and voice notes**: they list
the models of all accounts you have connected, and no other sign-in is needed. They are on the page of each such account too.
When a model you chose for pictures is gone, another one of the same account makes them, and your agent tells you.

A server of your own can do both, and comes after the accounts above, that of the agent's model first. When its list of
models has one for pictures (such as `dall-e-3`, `flux` or `stable-diffusion`) or for recordings (such as `whisper`), the app
finds it by itself and offers the server on the page. The app reads the list when you add the server and once after each
start, or when the phone is on another network if the server did not answer.

Without such a model in its list, a server that has `/audio/transcriptions` is still tried with voice notes: after the others
and before the phone, with the model `whisper-1`; `stt.<id>.model` in
[the configuration](configuration.md) names another one. A server that answers that it cannot do it is not asked again until
the app starts anew or you change its key or address, and one that cannot be reached is left out for ten minutes.
A server whose list has a model for recordings is left out for ten minutes too when it refuses, unless you chose it. For
pictures, name the model your server makes them with in `image_gen.model`.

Choose **Only this phone** if recordings must not go to a company. The phone then writes them down itself, as it also does
when no account can. That takes an iPhone or Android 13 or later, speech recognition that works offline in your language,
and the permissions the phone asks for when you dictate for the first time. It listens for the language chosen under
**Voice**. When the phone lacks that language or could not write down a recording, the app says so.

**Settings**, **Voice**, **Recognize speech with TinyASR** does it without the recognition of the phone, from Android 10 on
and without the internet. [TinyASR](https://github.com/dkaraush/tinyasr) is a small program inside the app. Turning it on
downloads its model for the language you speak, about 30 to 40 MB; turning it off deletes that. It then hears you when you dictate
and talk as well, but not in live calls. It knows about 75 languages. For others, and until the download is there, the phone does it.

Both cost extra: a minute of speech well below one cent, a picture a few cents.

## Live calls

With a Google Gemini account, talking with an agent of this phone is a live call: a model for calls hears your voice itself and
answers aloud. You can speak at any time, also to interrupt it. It has the tools, the memory and the chat of the agent, and what was
said is in the chat afterwards. When it needs your permission, a card appears, and only a finger answers it: a spoken yes does not
count. The call goes on while you use another app or the phone is locked.

The arrow at the top makes the page of the call small, and so does going back. A strip at the top of the app then shows who speaks
and has the buttons to mute and to end the call. Meanwhile you can read the chat, open others, and write or add a
picture, which the agent answers in the same call. The same goes for talking without a live call.

**Settings**, **Voice**, **Live calls** has the choices:

- **Account for calls**: by itself only agents that use the account anyway hold live calls. Choose the account to have
  all of them do so, whatever model they think with, or turn live calls off.
- **Model for calls**: the best one the account has, or one you choose.
- **Voice in calls**: one of 30.

Without such an account the phone recognizes what you say and reads the answers aloud, with every model. The app also does that when a
call cannot begin, and says so.

A live call costs more than writing, some cents for a minute in which both speak. `voice_call.model` in
[the configuration](configuration.md) also takes a model that is not in the list.

## When a model does not answer

Another one takes over by itself as soon as you have a second account: the model you last used with it, or the one
that is recommended. Models that can do about the same come first, those on the phone or in your home network last. A line below
the answer says once which model answered and why. The next message goes to the model you chose again.

Under **AI account**, **Advanced**, **If it doesn’t answer** you decide this yourself: choose the models and their
order, or **Never**. On the page **Model** of an agent you decide it for that agent alone.

The app tries a model up to three times after a passing error, then takes the next. When there is no other, it goes on
trying for about four minutes, also through a dead spot in the middle of a task. Offline, it waits for the
network, for up to six hours, or a day when somebody wrote in a messenger, and then goes on by itself. Waiting uses hardly any battery. If the
system has stopped the app meanwhile, the work goes on when you open it.

Many companies count their limits for each model. When the free requests of one are used up for today, choose another model of
the same account: it may still answer.

## Cost

FlutterClaw is free. Your AI provider charges for what agents read and write. Every step sends the
conversation again, so long chats and many tool calls cost more.

**Settings**, **Usage** estimates the cost by day, agent and model. The bill of the company may differ. To spend
less, start a new chat for a new subject, and give [routines](routines.md) a cheaper model.

## What goes wrong

| What you see | What to do |
|---|---|
| **Key not accepted** | The key was deleted or has expired. Choose **Replace key** or **Sign in again** |
| **Key lacks a permission** | The key may not use the models. Change its permissions at the company, then choose **Use again**, or replace it |
| **No credit left** | Add credit at the company, then choose **Use again** |
| **Not working** | The company answered with an error. Choose **Check now** later |
| No server answers at your own address | Check that it listens to the network and that the phone is in it |
| Your agent forgets the start of a chat | Give the server a larger context window, see above |
