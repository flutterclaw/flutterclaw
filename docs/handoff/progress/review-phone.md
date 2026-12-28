# review-phone: done

- All areas reviewed; every defect has a test. Rename Ability -> PhoneAbility done in package and app.
- fc_phone: format 0 changed, analyze clean, tests 179 (lending) + 297 (tools) + 130 (web) passed;
  476 passed again in America/New_York and in Asia/Kolkata.
- App: analyze of lib/app lib/local lib/features test/app test/support clean.
- For the owners of lib/device (read only, nothing edited there):
  - personal/calendars.dart `events`: loses events without length that begin at `from`.
  - body/**: import HealthMetric/HealthEntry from fc_phone, no dependency on fc_hermes needed.
  - web: the limit of 60 messages no longer counts refused parts (fixed by its owner).
- test/app/parts/cards_test.dart:151 looks for "Don't allow" with a straight apostrophe; the words of the app
  have a typographic one.
