look_ios · list after the tour of the real pictures (01:45)
System first:
1. Large titles: engine uses SF *Text* cut (opsz 17) for the default family at any size. Use 'CupertinoSystemDisplay' (engine: cut at 29) from 20 pt on, tracking of the Display table (34 +.37, 28 +.36, 22 +.35, 20 +.38). Also when text grows with the user's size.
2. Italics: engine gets SF italic AND skews it by 14 degrees. Use the Display cut (no italic face registered, so slanted once) with tracking .4.
3. Amber: ring and symbol stay amber, words of status in label color.
4. "a · b" wraps with the dot at the start of a line.
5. FcIcon.key; filled symbol of selected tab in drawn bar; stand-in == native.
6. Selected row beside a page: rounded, not a full rectangle; placeholder of an empty pane quieter and on the color of its page.
7. chat/add glass: bars vanish under menu. Real shadows in pictures.
Pages: routines rows (5 lines), machines bare, welcome links, chat pill truncates with room, accent of voice button differs between Chats and chat, next runs note, one-machine list, Signal mark, 310 % words, Spanish.
DONE in code, waiting for a slot to run tests (01:45): FcType.apple (display cut, by shown size), slanted once, amber/green only on symbols, FcIcon.key + filled tabs, stand-in like native
(filled tabs, orb with emoji, sidebar), rounded selection in grouped lists, wide buttons 44, talk button in the color of the agent (stop is ink), pill drops "Claude" before it cuts,
quiet placeholder of panes, lib/app/parts/faces.dart, machines rows with faces, routine rows without the machine, welcome links smaller and apart, This phone as a card on top of Settings.
READY 01:52 packages/fc_design (my files; failures left in its tests belong to others: fields_test/notice_test) lib/app lib/features/{machines,routines,settings,welcome,chats,inbox} docs/architecture/design.md lib/words
Pictures: scratchpad/look_ios/tour.sh writes build/shots/look_ios
READY 02:10 the same paths and packages/fc_design/lib/src/controls/{balanced_text,fields/text_field_apple,feedback/surfaces}.dart: balanced lines for centered text, fields on gray pages are white groups, cards there have no edge, closer groups.
Note: fields_test "a text begins where its language begins" and material_look_test (3 tests) fail in the tree since 01:46; not mine.
