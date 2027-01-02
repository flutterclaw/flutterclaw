# Automation

At the end, n8n, Zapier, a script or another program sends something to an agent on your phone and gets the answer.

The phone has an API server that speaks like the one of Hermes Agent and takes the requests of programs made for
OpenAI. Something that only has to start a [routine](#start-a-routine) gets a key that can do nothing else. Programs
made for FlutterClaw 1 can go on as they are, see [below](#from-flutterclaw-1).

The program has to reach the phone, so leave **Answer all the time** on the page **Connect** on. When an iPhone has restarted or iOS has
ended the app, open it once. A cloud service such as Zapier cannot reach a
phone at home. Run your automation in the same network or the same Tailscale network, or put a tunnel on the phone. Its name
is accepted for `/v1/tasks` and the addresses of routines; for the rest, add it to `gateway.allowed_hosts`.

## Get ready

1. Open **Connect**, **Advanced**, **Who has access** and choose **Same Wi-Fi or VPN**. A program on the
   phone itself can use `127.0.0.1` without this.
2. Make a key, on the same page.

The port is 8642 (`gateway.peer_api_port`). To close it, turn off `gateway.peer_api` under **Settings**, **Advanced**.

Choose the key by where the text comes from.

| Key | Made under | Use it for |
|---|---|---|
| Program | **Another program** | Your own scripts. It can read and write chats. Leave the two switches off unless you need them |
| Agent | **Another agent** | Text that strangers write, such as a web form or an email. Agents then cannot reach private data with it, and cannot approve anything |

## Ask and get the answer

The examples use these two lines.

```sh
PHONE=http://192.168.1.20:8642
KEY=<your key>
```

```sh
curl "$PHONE/v1/chat/completions" \
  -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" \
  -d '{"messages":[{"role":"user","content":"Sum up this order: 3 lamps, 1 desk"}]}'
```

The answer is in `choices[0].message.content`. Add `"stream": true` to get it piece by piece. `model` may be left
out: the agent uses its own whatever you write there. The answer then has the name of the agent as its `model`, or, if
you asked for a model, the one that wrote it.

When the agent makes a small picture for you, up to 1 MB, it is inside the answer as Markdown, with a `data:image/...` URL.
Of a larger picture, a recording or another file the answer has only the name. The file itself stays on the phone, in
the chat with this answer.

To send a photo along, put it into the message as base64. The picture may be up to about 7 MB.

```sh
printf '{"messages":[{"role":"user","content":[{"type":"text","text":"What is this?"},
  {"type":"image_url","image_url":{"url":"data:image/jpeg;base64,%s"}}]}]}' "$(base64 < photo.jpg | tr -d '\n')" |
  curl "$PHONE/v1/chat/completions" -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" -d @-
```

Programs made for OpenAI take `http://192.168.1.20:8642/v1` as the address and the key as the API key.

To keep one conversation going, send the same name in the header `X-Hermes-Session-Id`, such as `orders`. With
`/v1/responses` you can do the same with `"conversation"`. A program that serves several people
and sends no such name can tell them apart with the header `X-Hermes-Session-Key`.

```sh
curl "$PHONE/v1/responses" \
  -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" \
  -d '{"input":"A new order came in: 2 chairs","conversation":"orders"}'
```

## Send and do not wait

A run returns at once. This is what you want for events, such as a new order.

```sh
curl "$PHONE/v1/runs" \
  -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" \
  -H "Idempotency-Key: order-4711" \
  -d '{"input":"Order 4711 was paid. Tell me if something needs my attention."}'
```

The reply holds a `run_id`. The `Idempotency-Key` makes a repeated request count once for 24 hours, so a retry of
your automation does no harm.

```sh
curl "$PHONE/v1/runs/<run_id>" -H "Authorization: Bearer $KEY"
```

`status` is `queued`, `running`, `waiting_for_approval`, `completed`, `failed` or `cancelled`. The answer is in
`output`. `GET /v1/runs/<run_id>/events` streams what happens, and `POST /v1/runs/<run_id>/stop` stops it.

## Start a routine

A routine with **When something happens** and **A program calls** has an address of its own. It is the safest way for
events, because the key of a routine starts that routine and reads nothing.

1. Make the routine. Write what the agent should do with what the program sends.
2. Open its page. Tap **Make a key** and copy the line. It is shown once.
3. Let the program send a POST to the address on that page:

```sh
curl "$PHONE/v1/hooks/<id of the routine>" \
  -H "Authorization: Bearer <key of the routine>" \
  -H "Idempotency-Key: order-4711" \
  -d '{"order":4711,"paid":true}'
```

The body can be any text up to 256 KB. The agent reads up to 24,000 characters of what comes together, as
text from outside, not as something you said.
The answer `202` means that it is stored. What comes within half a minute makes one run together.

| Answer | Meaning |
|---|---|
| `401` | The key is wrong, or the routine does not wait for a program |
| `409` | The routine is paused |
| `413` | More than 256 KB |
| `429` | 100 calls are waiting already |

## When the agent needs a yes

Some actions need your approval. The request then waits up to five minutes (`approvals.timeout`). A run shows
`waiting_for_approval` with the question in `pending_controls`. `/v1/chat/completions` just stays open, so set a
time limit in your program.

Answer on the phone. A key with **Answer requests** turned on can also answer:

```sh
curl -X POST "$PHONE/v1/runs/<run_id>/approval" \
  -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" \
  -d '{"choice":"deny","request_id":"<request_id>"}'
```

The choices are `once`, `session`, `always` and `deny`.

## Routines

`GET /api/jobs` lists the routines of an agent; `?include_disabled=true` adds those that are paused. A key with
**Change agents and settings** turned on can also make, change and start them:

```sh
curl "$PHONE/api/jobs" \
  -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" \
  -d '{"name":"News","schedule":"every 2h","prompt":"What is new in chess?"}'
curl -X POST "$PHONE/api/jobs/<id>/run" -H "Authorization: Bearer $KEY"
```

`PATCH` and `DELETE` on `/api/jobs/<id>` change and delete one, `/pause` and `/resume` behind it do what they say.

## From FlutterClaw 1

`POST /v1/tasks` works as before, with `message` (or `text`) and, if you want, `session_key`: at the same port, 18789
unless you had changed it, and with the same key, listed as **Version 1**. If version 1 was open to your network, version 2 is
too. The address is also at the port from [above](#get-ready). The answer is `202`, and has a `run_id` besides, for
`/v1/runs/<run_id>`.

Every task is taken. Those with the same `session_key` are answered one after another, in the order they came. Those with different
ones run side by side, up to three at once and two while the phone saves energy, and the rest waits. A `session_key` may be any name of up to 256
characters, also one with a slash.

```sh
curl "$PHONE/v1/tasks" -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" \
  -d '{"message":"Order 4711 was paid"}'
```

Programs that used the WebSocket at that port go on too, with `connect` and `chat.send`. Their other methods are gone: use the
API server for them. Through a tunnel, the WebSocket needs the name of the tunnel in `gateway.allowed_hosts`.

For something new, use `/v1/runs` or a routine. The old key counts as a program of yours. If strangers write what is sent,
such as a web form, make a key for an agent instead, or a routine that waits for a program.

## Another agent than the default

Put `/p/<agent id>` in front of the path, for example `$PHONE/p/work/v1/runs`. The first agent is `default`. This
lists all of them, each with its id as `name`:

```sh
curl "http://192.168.1.20:9120/api/profiles" -H "Authorization: Bearer $KEY"
```

## On the same phone

- **iOS**: the app brings actions to Shortcuts and Siri, so you need no server: **Ask an agent** and
  **Run a routine**.
- **Android**: tools such as Tasker can call `http://127.0.0.1:8642` while the app runs.

## Limits

| Limit | Value |
|---|---|
| Requests an agent works on at once | 2. More get `429`, so try again. Calls of `/v1/tasks` wait instead |
| Size of a request | 10 MB |
| Files | Images only, as `data:image/...;base64` URLs, up to 20 |
| Encryption | None in a Wi-Fi network. Use Tailscale |

`GET /health` needs no key and tells you whether the server is there.

To let the phone start something itself, on a schedule or because something happened, use [routines](routines.md). To write to your agent by
hand from elsewhere, use a [messenger](messengers.md).
