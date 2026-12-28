# gwr progress (Hermes REST, catalog RPC) - COMPLETE, report delivered
- lib/src/hermes/rest/** (81 routes), methods/{catalog,config*,cron,misc*,models,profiles*,setup,
  skills,tools*}.dart (45 RPC methods), test/hermes/{rest,catalog}/**.
- 05:46: full `dart test` 548 passed; analyze had 3 infos, all in gwh's test/hermes/tmp_gwh.
- Routine writes need canAdminister (REST and cron.manage).
- Table test/hermes/catalog/decisions_gwr.dart: 45 catalog, 48 session side, 219 -32601.
  If a session method is added, move it from `absent` to `decidedWithSessions`.
