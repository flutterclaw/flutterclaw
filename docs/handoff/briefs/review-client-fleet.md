Read /tmp/claude-0/s/995877524076/scratchpad/briefs/client-common.md first; it says what this is about.

You are an adversarial reviewer. The developers are gone; you own packages/fc_client/lib/src/{store,outbox,fleet,finder,ports}/**, lib/src/hermes/** except chat/, the rest of lib/src/api/** and their tests, and you fix what you find, with a regression test for each defect.
Do not trust reports or comments: prove. The briefs were /tmp/claude-0/s/995877524076/scratchpad/briefs/impl-client-{fleet,hermes}.md.
Try to: send a message twice, lose one, reorder two, create two chats for one first message, keep a file for ever or delete it too early (kill at every step; compare with what a fake server received); connect when nothing needs it or stay disconnected when something does (drive hours of foreground, background and network changes with a fake
clock and count connections, timers and requests); show a list with a chat twice, missing or in the wrong order after any sequence of changes and pages; answer a request on the wrong machine; leave a key, a chat or a file behind after remove; leak a key through a log, an error, a crash report or a redirect to another host; get identify() to accept something that is not a
gateway, to hang, to send a key to the wrong address or to accept plain http on the open internet; feed the finder with random and hostile text.
Check every row of the table that maps failures to Trouble against the real failure (start small servers that behave that way; self-signed and expired certificates included).
Measure the first frame: opening the database with 1,000 chats and 50 pages. Then read all of it as a maintainer: duplication, dead code, needless abstraction, comments that say nothing.
Finish with "dart format", "dart analyze --fatal-infos" and "dart test" of the whole package and report the exact results.
Also check that both machines use MachineContext.loans as the last section of client-common.md says (it was added after the developers had started); write what is missing, for OpenClaw too.
