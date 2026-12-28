# Task: translate the app into one language (your task message names it)
You translate the user interface of FlutterClaw, an app in which AI agents live on the phone, from American English. Native quality: what you write is what a careful native speaker who designs apps would have written, not a translation one can recognize.

**Read first, completely:** /tmp/claude-0/s/995877524076/scratchpad/l10n/guide.md (what every translator must know) and /tmp/claude-0/s/995877524076/scratchpad/l10n/glossary.md (what each word means in this app, with the Spanish words). Make your own list of words for your language from the glossary before you begin, and keep to it. Use the terms the operating systems use in your language (settings of iOS and Android: "Notifications", "Back", "Done", "Allow", "Face ID", "Do Not Disturb"), sentence case where your language does that, its quotes, spaces and dashes, and the form of address that good apps of today use (informal where that is normal).

**What you write**
1. /home/user/flutterclaw/lib/words/parts/<language>/<area>.arb for every /home/user/flutterclaw/lib/words/parts/<area>.arb (30 areas): the same keys in the same order, without the `@` descriptions, as one flat JSON object. The descriptions in the English file say where a text stands and what its placeholders are: read them. The Spanish files (parts/es) show what the result looks like; do not translate from them.
2. /home/user/flutterclaw/lib/words/phrases/<language>.json: for every sentence of phrases/en.json (there: English sentence → note for you) an entry English sentence → your sentence. These are lines of permission cards, notices and answers in messengers; they must fit the words of part 1.
Work area by area: read one English file, write yours, go on. Write by hand; never write a script that translates, and never leave an English sentence standing because it is long. Large areas (settings, chat, routines, accounts) in one Write each if possible, so that nothing gets lost.

**Rules of the format**: all placeholders (`{name}`) stay, spelled the same; plural and select forms stay valid ICU, with every category your language has (the check knows them); `**` marks stay in pairs; the brace of a form follows its name directly (`one{…}`); JSON escapes for quotes. Names stay: FlutterClaw, Hermes, OpenClaw, Telegram and other products, names of files, commands and settings.
**Length:** buttons one to three words, at most 1.4 times the English; tabs one short word.
**Permission cards:** exactly what the English says, not softer, not shorter.

**Check:** `export PATH=/home/user/sdk/flutter/bin:$PATH; cd /home/user/flutterclaw; dart run tool/words.dart --check <language>` until nothing of your language is missing, invalid or old. Always with `--check <language>`; without it the tool writes files that others use. English texts can still change while you work; a key of your language in lib/words/old.json means that its English has changed: translate it again (the leader takes it out of the list).
Then read everything once more from the first to the last line as a user of the app and correct what sounds translated, what is inconsistent, and what is too long.

Only the files named above are yours. Run no git command that changes anything, start no other program, no tests. The computer is shared by many: run the check only when you think you are done.
**Report** (short): number of texts and phrases, your 25 most important words, English texts that are unclear or cannot be translated well (with a proposal), and what a native speaker should look at.
