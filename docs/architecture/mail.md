# Email

The agents of the phone read, sort and send the mail of its owner. `fc_mail` speaks the protocols and knows
nothing of agents. `fc_runtime` keeps the accounts (`services/mail`) and has the tool `email` (`tools/email`).
There is no mail program in the app: no list of messages, no copy of a mailbox. What an agent has read is in its
chat, and everything else stays with the mail service.

## The protocols

`fc_mail` is plain Dart on `dart:io` without packages of others.

- **IMAP4rev1** (RFC 3501): `LOGIN`, `AUTHENTICATE PLAIN` or `XOAUTH2`, `LIST` with the special folders of RFC 6154, `SELECT` and
  `EXAMINE`, `UID SEARCH`, `UID FETCH`, `UID STORE`, `APPEND`. `UID MOVE` where the server has it; otherwise it copies, marks and
  takes away exactly those messages (`UID EXPUNGE`). Without that command it clears the folder only if nothing else in it is
  marked as deleted.
- **SMTP** (RFC 5321) with `AUTH PLAIN`, `LOGIN` or `XOAUTH2`. A message goes to everybody it is for or to nobody: when one address
  is refused, it is not handed in.
- **TLS always.** Ports 993 and 465 are encrypted from the start, 143 and 587 with `STARTTLS` before anything is
  signed in. A server that does not offer it, or that sends more before encryption begins, gets no password.
  Certificates are always checked, and nothing in the app turns that off.
- **Limits** for everything a server or a stranger can choose: the length of lines, literals and answers, the number of
  folders and results, the depth and number of the parts of a message, the length of headers. Every answer has a
  time limit.
- **Messages:** headers in other alphabets (RFC 2047, 2231), parts, base64, quoted-printable, and the character
  sets that mail uses. The tables of the larger ones are made by `tool/charsets.dart`.

A connection lasts as long as one call. Nothing is kept open, so an account that nobody uses costs nothing. New mail
is not pushed.

## Accounts

An account is an entry in `email_accounts` of the configuration, and its password is `email_password_<id>` in the
keychain. The first account is the one that is used when none is named.

The servers come from, in this order: what the owner entered, the table of services everybody knows
(`known_providers.dart`), and what the domain publishes for mail programs (`autoconfig.<domain>`, then
`<domain>/.well-known/autoconfig`, over HTTPS only and without asking a third party). When none of them helps, the page
asks for them.

An account is stored only after both servers have let it in. What went wrong is a `MailFault`, for which the app has
its own words with what to do:

| Service | What it wants |
|---|---|
| Gmail, iCloud, Yahoo, AOL, Fastmail, Zoho, Yandex, Mail.ru, QQ, 163 and others | A password for apps. The page of the service where it is made is one tap away |
| GMX, web.de and others | That access by IMAP is allowed in their settings first |
| Outlook.com, Hotmail, Microsoft 365 | Its own sign-in, for programs that Microsoft has registered. The app has none and says so. Nothing is tried |
| Proton, Tuta | They let in no other program. The app says so |

**Gmail can be signed in to with Google** instead, on a build that has a client id ([release](../release.md#signing-in-with-google)).
The page of the system (`ASWebAuthenticationSession`) asks for `openid email profile https://mail.google.com/`, with PKCE and no
secret; Google names the address and the sender, unless the owner has entered a name. IMAP and SMTP then use `XOAUTH2`. The keychain keeps the refresh token in place of the
password, bound to the account the same way; access tokens stay in memory and are renewed when a call needs one. When
Google takes the sign-in back, the account has a fault and its page offers to sign in again.

A password belongs to the servers it was entered for. A change of the address or of a server in the
configuration, by whomever, leaves the account without a password instead of sending it to the new one.

## The tool

`email` has the actions `folders`, `search`, `read`, `send`, `mark`, `move` and `trash`. It is there when an account has a
password, and only for the owner: in the app, from a connected client, in their own chat of a messenger, and in
[routines](runtime.md#routines) that were allowed to.

- **Ids** hold the number of the message, the "validity" of its folder, the account and the folder. When a server has
  numbered a folder anew, an old id is refused and never means another message.
- **Reading** is private (`readPrivate`) and gives text of others. It does not mark a message as read. Text comes from the first
  megabyte. HTML is turned into text in an isolate that can be stopped, without what a reader would not see. Files are saved
  only when asked for, in `email/` of the workspace, under names of ours and never over another file.
- **Sending** is `outbound`. The card shows the account, everybody who gets it, hidden copies too, the subject, the files and the text.
  "Always" counts for exactly these people. After the agent has read text of others it asks again, whatever was allowed. A routine, where nobody
  can be asked, then sends only to the user's own accounts and to addresses that stand in its task, with
  [the same rule](security.md#what-a-routine-sends-after-text-of-others) as for messages. So "send me my inbox every morning" works, and an
  email cannot have anything sent to its author.
- **HTML** (`html` of `send`) is reduced to what its reader sees before it is shown or sent: scripts, style sheets, comments,
  hidden parts and attributes without a use are left out. The card shows the rest as text, with the addresses of links and
  pictures, and the same text goes along for programs that show no HTML.
- **Sorting** (`mark`, `move`, `trash`) is `outbound` too, with the senders and subjects on the card, which are looked
  up if the agent has not seen them. An answer for longer counts for the account and stands after reading, because nobody
  can sort mail without reading it; the card says so. `trash` moves to the trash of the service. Nothing deletes for good.
- **Once.** When the connection ends before the server has confirmed a message, the tool looks for it in "Sent" if the
  service puts it there by itself. Otherwise it reports that nobody knows, and does not send again. The copy in "Sent" is
  made afterwards where the service does not do it, and a failure there is no failure of sending.
- **Answers** carry `In-Reply-To` and `References`, and the message that was answered is marked so.

## Waiting for mail

A routine can wait for an email, see [What starts because something happened](runtime.md#what-starts-because-something-happened).
A look opens the inbox for reading and compares the number the next message will get. Only when it has changed the
headers of the new ones are read, the newest 2,000 at most, and sender and subject are compared on the phone. The task is
told of the newest 50 that count. A look ends after three minutes, whatever the server does meanwhile. Connecting or
checking an account, where the user waits, ends after one.
