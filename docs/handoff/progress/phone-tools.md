# phone-tools: HANDED IN (246 tests of test/tools/*.dart green, analyze clean on my files)
FakePhone: package:fc_phone/testing.dart (also RuleZone, LocalZone). fake_personal/fake_everyday are split into
fake_{calendars,reminders,contacts}.dart and fake_{everyday,doors}.dart; same names exported. Fakes are free to extend.
Tool interface: lib/src/tools/phone_tool.dart. App: PhoneTools(phone, tools: [...deviceTools(), ...], media:, agentName:).
HealthSummary(records, {zone}).read(start:, end:, metrics:, interval:, cancel:) unchanged.
CONTRACT (additive): Camera.letUserTake and PhotoLibrary.pick take maxSize/quality; Doors.settingsPages/openSettings
(enum SettingsPage); body.dart documents the units of totals.
