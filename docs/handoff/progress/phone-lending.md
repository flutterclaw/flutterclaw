# phone-lending
DONE: consent (lib/src/consent) and lending (lib/src/lending). 165 tests in test/lending pass, also in other time zones.
API for the app: LendingStore.open(path), PhoneLoans.start(phone:, store:, ask:, nameOf:, isOwn:, shell:) implements Loans;
  setAgents(machineId, profiles), refresh() (sandbox installed), forget(machineId), close(), gate. LendableShell(executor, directory).
CONTRACT (additive): PhoneReadings.lowMemoryLimit, .isDozing; PhoneApp.isSystem; AddressBook.search('') = first ones by name.
phone-tools: thank you, HealthSummary, LocalZone and PhoneToolError are used from here: please keep the signatures.
