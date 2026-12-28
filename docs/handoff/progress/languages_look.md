# languages_look
01:56 Written: test/support/shown_language.dart, test/flutter_test_config.dart (FC_LANGUAGE), harness, samples, all pictures tests use shownWords/shownPhrases/shownText;
fc_design testing.dart: shoot -> build/shots/<language>/ + cut.txt (texts with ellipsis). scripts/ci/language-pictures.sh, .github/workflows/languages.yml.
Next: first run in ar, then all; READY line; look; repair. Runner: languages_look/run.sh <lang> <names> <files>
READY 02:07 .github/workflows/languages.yml scripts/ci/language-pictures.sh test/pictures.dart test/flutter_test_config.dart test/support/ test/app/parts/ test/features/*/pictures_test.dart test/features/accounts/accounts_world.dart test/features/this_phone/worlds.dart packages/fc_design/lib/testing.dart
(analyzed and formatted; not yet run here, no slot of heavy for 10 min: the workflow is the first run. It must not hold back anything else.)

From the leader 02:10 (todo): 1 regional number/date formats; 2 32K vs 48,2 mil tokens; 3 phoneLinuxNotHere FcEmpty overflow + other SliverFillRemaining; 4 phoneHelper uses channelsConnected -> linkConnected; 5 Advanced settings in English in pictures; 6 settingsStorageOldKeep {day}. Second readers edit es,ru,uk,tr,id,ar,hi: look before editing
02:17 Regions done in code: lib/words/{languages,clock}.dart, FcApp.localeOf, test/words/languages_test.dart; English is now the fallback (was Arabic!). contextSize via shortNumber (keys accountsMemoryThousands/Millions removed); phoneHelperConnected new in all languages; FcEmpty intrinsic height (_NoWiderThan) + test controls/empty_test.dart; fr/it settingsStorageOldKeep. Tests not yet run.
Pictures now from a copy: languages_look/copy.sh then `heavy all.sh <langs>` -> tree/build/shots/<lang>
