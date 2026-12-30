# Connect

At the end, Hermes and OpenClaw on your computer use the agents on your phone, and the other way around.
Nothing connects until you allow it.

## Open your phone to others

1. On the phone, open **Connect**, **Advanced**, **Who has access**.
2. Choose **Same Wi-Fi or VPN**. The page shows **Address of this phone**, such as `http://192.168.1.20:9120`.
3. Under **Connect an app**, choose what you connect. Each entry shows the lines to copy.

A Wi-Fi network is not encrypted, so use it where you trust everybody, or use a VPN such as Tailscale. With
**Answer all the time** on the page **Connect** the connection stays when you leave the app. Android shows a notification for that, and an
iPhone something on the lock screen. The phone never listens on its mobile network.

**Has access** lists who got in. There you choose what each may do, and **End access** disconnects it.

## Hermes to the phone

Hermes shows your agents as profiles and your chats as sessions.

### Hermes Desktop

1. In **Who has access**, choose **Hermes Desktop**.
2. On the computer, open Hermes and go to **Settings**, **Machines**, **Saved connections**. Choose **Add machine**. Older
   versions say **Gateways** or **Connections**, and **Add connection**.
3. Choose **Remote machine**. Enter a name, and the address the phone shows.
4. Choose **Sign in**, **Sign in with FlutterClaw**. A browser page opens and shows a number of two digits.
5. On the phone, a request appears. Choose the same number.
6. In Hermes, choose **Save connection**.

A wrong number refuses the sign-in. Under **More options** you can limit what the computer may do.

### Hermes in the browser

Run this on a computer that has Hermes, then follow steps 2 to 6 above in the page that opens.

```sh
hermes webapp
```

### Hermes in the terminal

On the phone, choose **Hermes in the terminal**, your system, **Make the command**. Paste it on the computer:

```sh
HERMES_TUI_GATEWAY_URL='ws://192.168.1.20:9120/api/ws?token=<your key>' hermes --tui
```

It holds a key. It is shown once, and whoever has it can use your agents. For one question from a script:

```sh
HERMES_TUI_GATEWAY_URL='ws://192.168.1.20:9120/api/ws?token=<your key>' hermes chat -q 'What is on my list?'
```

When the agent needs your approval, the phone asks you and the command waits, up to five minutes. To go on with an
earlier chat, use `hermes --tui --resume <id>`; `hermes chat --resume` only finds chats of the computer.

`hermes -z` does not work with a phone. It fails with `invalid_params`.

### Another Hermes writes to your agents

On the phone, choose **Another agent**, turn on **Agents may write to yours**, enter a name and choose
**Make a key**. Run the line it shows on the other machine.

```sh
hermes peer add molty-phone --url http://192.168.1.20:8642 --key <your key>
hermes peer dm molty-phone "Is anything on the calendar today?"
```

Such an agent can chat. It cannot answer requests or change settings, and it gets no private data. An agent that
is not Hermes can use `http://192.168.1.20:8642/mcp` as an MCP server, with `Authorization: Bearer <your key>`. It
gets tools of the phone, not a chat.

A call waits while the phone asks you, up to five minutes (`approvals.timeout`). Give it more time than that on the
other side, or the call fails there while the phone still asks. In OpenClaw:

```sh
openclaw mcp add phone --url http://192.168.1.20:8642/mcp --transport streamable-http \
  --header 'Authorization=Bearer <your key>' --timeout 360 --no-probe
```

`--no-probe` is there because OpenClaw can check a server only while its gateway is stopped. In the `config.yaml` of
Hermes, the time is `timeout: 360`, next to `url` in `mcp_servers`.

## OpenClaw to the phone

### The OpenClaw app on another phone or tablet

1. On your phone, choose **OpenClaw app**. A code appears.
2. In the OpenClaw app on the other device, choose **Scan QR** and point it at the code. You can also paste the
   setup code there.

A code works once, for ten minutes.

The other device can also help your agents, with its camera for example. What it offers is under **Connect**, **Advanced**, **Who has access**, on the page of the device. Photos, recordings and changes stay off until you turn
them on there, for all devices that help.

### OpenClaw in the terminal

1. On the phone, choose **Another program**, enter a name and choose **Make a key**.
2. On the computer, use port 18789, not the address on that page.

```sh
openclaw tui --url ws://192.168.1.20:18789 --token <your key>
openclaw gateway call health --url ws://192.168.1.20:18789 --token <your key>
```

3. The first time, the phone shows **"…" wants to use your agents**. Compare the request code, choose **Allow**,
   and run the command again. Ignore a hint to use `openclaw devices approve`: you approve on the phone.

### The Control UI

The Control UI comes from an OpenClaw gateway on your computer. It can show the agents of your phone instead.

1. Open the page as `http://127.0.0.1:18789` or with `https`. On other `http` pages a browser cannot sign in.
2. On the phone, open **Settings**, **Advanced**, `gateway.allowed_origins`, and add that address.
3. Make a key as above.
4. In the Control UI, enter `ws://192.168.1.20:18789` as **Gateway URL** and the key as **Gateway secret**, then
   **Connect**.
5. On the phone, choose **Allow**.

If the page says **Conversation unavailable** when you load it again, choose **Log in** there. It means that the
gateway of the computer does not know the chat, and leads back to the phone.

## The phone to your machines

Open **Settings**, **Advanced**, **Machines**, **Connect a machine**. Type an address such as `192.168.1.20`, paste a link or a setup
code, or choose **Scan a code**. You need no port unless you changed it. **How do I find this?** helps in the app.

### A Hermes machine

Hermes listens only on its own computer until you change that. Choose one way.

**At home, or over Tailscale**

```sh
hermes webapp password                   # the name is admin, unless you add --username <name>
hermes gateway restart --detach          # only if Hermes already ran
hermes webapp --host 0.0.0.0 --no-open
```

Enter the address the last line prints, or the Tailscale address of the computer. With a Nous Research account,
`hermes webapp register --lan` replaces the password.

**Over Tailscale with HTTPS** (needs an account at Nous Research)

```sh
tailscale serve --bg 9120                # prints an address that ends in ts.net
hermes auth add nous                     # unless Hermes is signed in already
hermes webapp register --public-url <that https address>
hermes gateway restart --detach          # only if Hermes already ran
hermes webapp --host 127.0.0.1 --no-open
```

On the phone, choose **Sign in with the browser**. **Use a key** takes a session token, which Hermes accepts from
other computers only if you configured one for that.

### An OpenClaw machine

OpenClaw, too, listens only on its own computer at first. Choose one way, restart, and make a code.

```sh
openclaw config set gateway.tailscale.mode serve   # Tailscale, encrypted
openclaw config set gateway.bind lan               # or: your home network, not encrypted
openclaw gateway restart
openclaw qr
```

Set one of the two, not both. Scan the code with the phone, or paste the text below it. It works once.

On a network without encryption, a code gives the phone fewer rights. The agents you write to from there may then not use
every tool, such as those for other devices, and you cannot change the settings of the gateway. Use Tailscale or a key if
you need that.

Without a code:

- **Use a key**: the token or password of the gateway.
- **Accept on the machine**: the phone shows a line such as `openclaw devices approve <id>`. Run it there.

### Another phone with FlutterClaw

On the other phone, open it as described above. On yours, scan its code or type its address, and choose the
number on the other phone.

### Lend your phone to the agents there

Open **Settings**, **Advanced**, **Machines**, the machine, **Lend this phone**. Set each ability to **Off**, **Ask** or **On**.
**What happened** lists everything that was read or done, for 90 days.

A Hermes machine can use calendar, reminders, contacts, location, health, alarms and Linux. For
data it needs the Hermes Mobile plugin, which recent versions have. Otherwise run there:

```sh
hermes plugins install hermes-mobile-app-connector
hermes plugins enable hermes-mobile-app-connector
```

An OpenClaw machine has to accept the phone as a node. **Lend this phone** shows the command to run there. If you signed
in with a key, there are two, one after the other: `openclaw devices approve <id>` for the phone and
`openclaw nodes approve <id>` for what it lends. `openclaw devices list` and `openclaw nodes pending` show what waits.
OpenClaw also blocks some commands until you allow them:

```sh
openclaw config set gateway.nodes.commands.allow \
  '["camera.snap","camera.clip","contacts.add","calendar.add","reminders.add","system.run.prepare","system.run","system.which"]' \
  --strict-json
```

Leave out what you do not want. The three `system` commands belong together: they are for Linux. An agent runs a
command there with its tool `exec` and `host: "node"`, and the phone asks you before each one unless you set
**Linux** to **On** for this machine.

## From outside your home

Install Tailscale on both and sign in to the same account.

- **Computer to phone**: choose **Same Wi-Fi or VPN** on the phone. Use the address marked **In the VPN**, or the
  `.ts.net` name of the phone. Tailscale encrypts the traffic.
- **Phone to computer**: enter the Tailscale address or the `.ts.net` name of the computer.

## It does not connect

| What you see | Why | What to do |
|---|---|---|
| Nothing answers, or a time out | Another network, or the app has ended | Choose **Same Wi-Fi or VPN**, open the app, look at **Answer all the time**, check that both are in one network |
| **No network** on the phone | No Wi-Fi and no VPN | Join one. Mobile data alone does not count |
| **Another app uses port 9120** (or another) | A second program took the port | Choose **Use port …**, then use the new address |
| Guest or office Wi-Fi, address is right | The network keeps devices apart | Use Tailscale, or another network |
| `Too many sign-in requests are waiting` | Several unanswered sign-ins | Answer them on the phone, or wait five minutes |
| The sign-in page says the request expired | It lasts five minutes | Start again on the computer |
| Hermes terminal: `Gateway connection failed` | Wrong or ended key, or wrong address | Make a new line under **Hermes in the terminal** |
| OpenClaw: `token mismatch` or `token missing` | Wrong key, or none | Make a key under **Another program** |
| OpenClaw: `pairing required` | The phone waits for you | Choose **Allow** on the phone. A request lasts five minutes |
| OpenClaw: `setup code invalid, expired` | Used, or older than ten minutes | Choose **New code** |
| OpenClaw: `plaintext ws://` error | The address is not private | Use a home network address or Tailscale |
| Control UI is refused at once | Its address is not allowed | Add it to `gateway.allowed_origins` |
| Refused by name, works by address | The phone does not know the name, as behind a proxy | Add it under **Settings**, **Advanced**, `gateway.allowed_hosts` |
| Phone: **Nothing answers at that address** | Machine off, or in another network | Turn it on, and check that both are in one network |
| Phone: **The machine is there, but its program is not running** | It is not running, or it listens only to itself | Do the steps for that machine above |
| Phone: **This connection is not encrypted** | Plain `http` to a public address | Use Tailscale or HTTPS |
| Phone: **The certificate of this machine is not trusted** | Self-signed certificate | Use a certificate the phone trusts, or Tailscale |
