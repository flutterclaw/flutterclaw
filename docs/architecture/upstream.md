# Following Hermes and OpenClaw

FlutterClaw lives next to two projects that move fast. Version 1 fell behind
because nobody noticed what had changed; [since-version-1.md](since-version-1.md)
lists what that was and what became of it. Version 2 keeps the commits it was built
against in [`tool/upstream/pins.json`](../../tool/upstream/pins.json) and compares
them with the main branches:

```bash
dart run tool/upstream.dart            # both
dart run tool/upstream.dart hermes     # one of them
```

The report says, in this order:

1. **Changed, and we use it.** Methods, events and requests that our sources
   mention, with each field that came, went or changed its type. For OpenClaw also
   the protocol versions and the scope that a method needs.
2. **New.** What we could offer.
3. **Files to read.** Sources that decide about sign-in, pairing, replay, devices
   and nodes. A schema does not show a new rule in there.

A [workflow](../../.github/workflows/upstream.yml) runs it every Monday. A red run
means that the first list is not empty. GitHub stops scheduled workflows of a
repository without activity after 60 days; the *Actions* page turns them on again.

## Catching up

1. Read the report. Most changes are new optional fields. What needs care:
   - **For our gateway** (`fc_gateway`): a field that became required in a result
     or an event, and a parameter that clients may now send or leave out.
   - **For our clients** (`fc_hermes`, `fc_openclaw`): a field that went away or
     changed its type, and a parameter that became required.
2. `dart run tool/upstream.dart hermes --pin` follows today's version. It also
   renews the schemas that our tests check every message against, so that the
   tests name what does not fit:

   ```bash
   dart run tool/check_packages.dart fc_hermes fc_gateway fc_client
   ```

   A new method makes `fc_gateway` fail too, until somebody decides whether the
   phone serves it, answers it with an empty list, or refuses it.
3. OpenClaw has no published schema. After `--pin`, compare the listed files under
   `packages/gateway-protocol/src/schema` with `packages/fc_openclaw/lib` and
   `packages/fc_gateway/lib/src/openclaw`. Write new methods into
   `reference_methods.dart` of the tests of `fc_gateway`, with the scope of the
   reference. A test then asks what the phone does with each of them. The main
   branch is ahead of the releases, so the programs of step 4 may not know them
   yet.
4. Run the conformance checks against the real programs. They are described in
   [hermes.md](hermes.md#conformance) and [openclaw.md](openclaw.md#conformance).
5. Update the version and the tables in these two documents, and the changelog.

## The list of harmful skills

`packages/fc_runtime/lib/src/services/skills/revoked_list.g.dart` has the repositories of the
[list that Hermes publishes](https://hermes-assets.nousresearch.com/api/revoked-skills.json),
and `hidden_code.dart` beside it finds code that unpacks itself the way `tools/skills_guard.py`
of Hermes does. Both are under the MIT license, Copyright (c) 2025 Nous Research. Before a
release, renew the list:

```bash
cd packages/fc_runtime && dart run tool/gen_revoked_list.dart
```
