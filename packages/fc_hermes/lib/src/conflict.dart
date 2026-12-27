/// Whether [reason] says that a session is no longer the one a change was based
/// on: somebody else has changed it, or a turn has begun in the meantime.
bool isConflict(String? reason) =>
    reason == 'revision_conflict' || reason == 'stale_generation';
