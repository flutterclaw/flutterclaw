# app-chat (state 2026-12-27, 17:16): finished, report handed in
Done: ChatPage, ChatDetailsPage (also as the fourth pane), composer, work, cards, empty chat, viewer.
New today after 15:30: repairs.dart (ways out of a failure: never twice what was begun, "Try again" after a repair,
the billing page), links.dart, question of a machine before a model or a message ("Send anyway").
Words: lib/words/parts/chat.arb. Strings of the chat components: lib/words/design_words.dart, set once in lib/app/app.dart.
Tests: test/features/chat. Last run on a clean copy of 17:02: test/features/chat, test/app, test/words,
test/features/chats: 366 passed. fc_design test/chat, test/app: 200 passed.
Open, not mine: outbox_store.dart does not write down Trouble.question; drafts lose files after a day; talk.dart resends
without showing the question.
