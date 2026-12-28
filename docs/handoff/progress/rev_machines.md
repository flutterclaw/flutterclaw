# rev_machines (machines, this_phone, lending)
Scratch: scratchpad/rev_machines: c.sh = tests/analyze in a private copy (snap.sh renews it), t.sh = shared tree, arb.py = edit words, sheet.py = pictures side by side.
## Done: lending
- OpenClaw names no agent: one decision for the machine (borrowers.dart), used by lending + machines (machine_lending.dart shared; machines/parts/lending_section.dart gone).
- Off is off for both kinds; scope races; history keeps entries when a read fails; words made true.
- lib/app/parts/{page_head,steps}.dart: moved from machines/parts.
## Next: this_phone, then machines, then pictures (310 %, mirrored), strict.sh, report
## Done: this_phone
- Addresses only where a port answers; guides stop at a taken port / agents not ready; "off" shown truthfully; end access survives the list being faster; no Linux on iOS; guide words (Add machine/Save connection/PowerShell/key needed); FakeConnections.revoking (test hook); sample wlan0 not private.
## Done: machines (code+tests)
- Removal said although the page's machine is gone; true trouble on the machine page; stale checkup cleared; guide commands corrected; remedy `hermes webapp --no-open`; words.
- Next: pictures at 310 %, 320 pt, mirrored (scratch test tree/test/features/x_extreme_test.dart), strict.sh, final checks, report.
## Coordinator's three findings (done, code+tests)
- Lending by kind of machine (lending_model `Usable`), LendingObstacle (missing plugin via Trouble.missing, fc_client lending.dart/info.dart), BackgroundRow on This phone (Outside.isFreeInBackground, phone_outside, phone_parts line), find guide without account first. FAB of fc_design fits large text.
## All done, final checks green; only the report is left.
