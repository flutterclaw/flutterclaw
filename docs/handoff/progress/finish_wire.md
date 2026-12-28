# finish_wire
21:55 started; working on point 1 (system.run.prepare)
22:20 1 (prepare + spare second card + node started before key stored), 2, 3 written with tests; live test W/finish_wire/live.sh (gateway oc/start.sh port 18889) running. Next 4
00:55 resumed. Point 1 proven with the real gateway (one card, output back). 4, 5 (fc_core json_lane), 14 done with tests; 6 code done, tests running
READY 01:05 packages/fc_openclaw packages/fc_core/{lib,test} packages/fc_hermes/{lib/src/{connection,device_access},test,live} packages/fc_phone/{lib/src/{lending,consent},test/lending} packages/fc_client/{lib/src/{openclaw,ports,hermes/lending.dart},test/{openclaw,hermes/lending_test.dart}} (points 1-5, 14)
01:25 8 (page of a helper, switches, setting in the schema), 9, 10, 11, 13, 15 (hub looks at a wake), 16 (said in openclaw.md), 17 (gatekeeper -> device_book, connection -> connect_checks), 18 (/api/jobs), 19, 20 written; 12 not done on purpose (risk only on folder/site cards). Tests wait in heavy: b.out, c.out
READY 02:12 packages/fc_gateway/{lib/src/{api,openclaw},test/{api,openclaw}} packages/fc_hermes/{lib/src/http,test/http} packages/fc_design/test/chat docs/{connect,automation}.md docs/architecture/{openclaw,security,energy}.md (9-14,16-19); fc_channels and the app part (6,7,8,15,20) wait for their tests
