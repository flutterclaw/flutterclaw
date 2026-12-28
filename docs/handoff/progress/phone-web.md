# phone-web progress: COMPLETE, handed in
Tools: `browserTools()` (8 browser_* tools), `ScreenTool()` (Android), `PdfTool()`; exported from fc_phone.dart.
App: `PhoneTools(phone, tools: [...deviceTools(), ...browserTools(addresses: WebAddresses(allowedHosts: ...)), screen, const PdfTool()])`;
call `screen.endTurn(turnId)` when a turn ends.
Contract changes: web_view.dart (async `allows`, `proxy`, `memoryWarnings`, `picture(maxSize)`, `letUserContinue(cancel)`), papers.dart docs.
Changed though not mine: lib/src/testing/fake_web.dart (same additions).
Script: edit lib/src/tools/web/script/*.js, then `dart run tool/gen_page_script.dart`.
Tests: test/tools/web (Chromium through Playwright, skipped without it), test/tools/screen, test/tools/paper.
