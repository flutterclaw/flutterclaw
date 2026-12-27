/// When a message reaches the agent.
enum FcSendMode {
  /// It starts to work on it.
  now,

  /// It works on something else and takes this into account at once.
  steer,

  /// After what it does now.
  queue,
}

/// What the round button of the composer does. One place, one meaning at a time.
enum ComposerRole { talk, send, stop }

/// [canSend] is false while something of the draft is not ready to be sent, and
/// [guarded] shortly after a message has been sent.
///
/// The button is enabled only if the second value is true.
(ComposerRole, bool enabled) composerRole({
  required bool hasDraft,
  required bool canSend,
  required bool working,
  required bool canStop,
  required bool canTalk,
  bool guarded = false,
}) {
  // The agent goes on while the user writes: the draft can be sent, and only then
  // the line of the work shows a button that stops it.
  if (hasDraft) return (ComposerRole.send, canSend && !guarded);
  if (working) return (ComposerRole.stop, canStop && !guarded);
  if (canTalk) return (ComposerRole.talk, !guarded);
  return (ComposerRole.send, false);
}
