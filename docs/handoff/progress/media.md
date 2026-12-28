# media
READY 20:50 packages/fc_llm, packages/fc_runtime, packages/fc_channels, packages/fc_daemon, lib/host/phone_host.dart, lib/local/node/remembered_secrets.dart, test/local/accounts_test.dart, tool/reference.dart, docs, lib/words/phrases/en.json
READY 20:50 packages/fc_native: pigeons/hearing.dart, lib/src/{hearing.g.dart,api/native_hearing.dart,testing/fake_hearing.dart}, android/.../{Hearing.g.kt,hearing/}, its test, and my lines in FcNative.kt, native.dart, fc_native.dart, testing.dart, test/platform_test.dart, test/host/phone_host_test.dart (these six files also have lines of whoever adds voice and lock)
Flutter tests of these NOT RUN here (no slot): test/host/phone_host_test.dart, test/local/accounts_test.dart, packages/fc_native/test. Kotlin of hearing/ compiled with kotlinc against android-37, its unit test passes; no Gradle, no lint.
Done: 1 files, 2 voice notes, 3 image_generate, 4 docs. 5 is for wiring:

For wiring, rows for media (AI providers page), two choices each saved with runtime.config.patch:
- "Voice notes" -> `stt.provider`: `auto` "Choose for me" | each connected provider with a non-empty `mediaModels(id, MediaTask.transcribe)` (ids openai, groq, mistral, gemini, openrouter) by its name | `local` "Only this phone" (iOS, and Android 13 and later);
  off is `stt.enabled: false` "Don't write them down". Explanation: "Written down for models that can't hear."
- "Making pictures" -> `image_gen.provider`: `auto` "Choose for me" | openai, gemini, openrouter, xai when connected | `off` "Never".
  Explanation: "A picture costs a few cents."
- A ChatGPT sign-in can do neither. When no connected account can: "Needs an account that can" with the way to Add an account.
Decisions: a voice note becomes the text of the message (content); other recordings and files are marked as text of others.
