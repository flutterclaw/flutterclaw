/// The tables of `whatsapp.db`, one entry for each version.
///
/// A column named `sealed` is encrypted, see `WhatsAppDb.seal`. The others are
/// what rows are found by, and times in milliseconds.
const List<String> whatsAppMigrations = [
  '''
  CREATE TABLE facts(
    name TEXT PRIMARY KEY,
    sealed BLOB NOT NULL
  ) STRICT, WITHOUT ROWID;

  -- One time only: a sender uses each of them once.
  CREATE TABLE prekeys(
    id INTEGER PRIMARY KEY,
    sealed BLOB NOT NULL,
    is_uploaded INTEGER NOT NULL
  ) STRICT;
  CREATE INDEX prekeys_to_upload ON prekeys(id) WHERE is_uploaded = 0;

  CREATE TABLE signed_prekeys(
    id INTEGER PRIMARY KEY,
    sealed BLOB NOT NULL,
    signature BLOB NOT NULL,
    created_at INTEGER NOT NULL,
    is_uploaded INTEGER NOT NULL
  ) STRICT;

  CREATE TABLE sessions(
    user TEXT NOT NULL,
    domain INTEGER NOT NULL,
    device INTEGER NOT NULL,
    sealed BLOB NOT NULL,
    PRIMARY KEY(user, domain, device)
  ) STRICT, WITHOUT ROWID;

  CREATE TABLE identities(
    user TEXT NOT NULL,
    domain INTEGER NOT NULL,
    device INTEGER NOT NULL,
    key BLOB NOT NULL,
    PRIMARY KEY(user, domain, device)
  ) STRICT, WITHOUT ROWID;

  CREATE TABLE group_keys(
    chat TEXT NOT NULL,
    user TEXT NOT NULL,
    domain INTEGER NOT NULL,
    device INTEGER NOT NULL,
    sealed BLOB NOT NULL,
    PRIMARY KEY(chat, user, domain, device)
  ) STRICT, WITHOUT ROWID;
  CREATE INDEX group_keys_by_sender ON group_keys(user, domain);

  -- Who already has the key of this device for a group.
  CREATE TABLE group_key_holders(
    chat TEXT NOT NULL,
    device TEXT NOT NULL,
    PRIMARY KEY(chat, device)
  ) STRICT, WITHOUT ROWID;

  CREATE TABLE lid_map(
    number TEXT PRIMARY KEY,
    lid TEXT NOT NULL UNIQUE
  ) STRICT, WITHOUT ROWID;

  CREATE TABLE devices(
    person TEXT PRIMARY KEY,
    list TEXT NOT NULL,
    at INTEGER NOT NULL
  ) STRICT, WITHOUT ROWID;

  CREATE TABLE trust_tokens(
    person TEXT PRIMARY KEY,
    -- Null when this device gave one and has none itself.
    sealed BLOB,
    at INTEGER NOT NULL,
    issued_at INTEGER
  ) STRICT, WITHOUT ROWID;

  CREATE TABLE groups(
    id TEXT PRIMARY KEY,
    sealed BLOB NOT NULL,
    at INTEGER NOT NULL
  ) STRICT, WITHOUT ROWID;

  CREATE TABLE inbox(
    seq INTEGER PRIMARY KEY AUTOINCREMENT,
    chat TEXT NOT NULL,
    sender TEXT NOT NULL,
    id TEXT NOT NULL,
    at INTEGER NOT NULL,
    sealed BLOB NOT NULL,
    UNIQUE(chat, sender, id)
  ) STRICT;

  CREATE TABLE sent(
    id TEXT PRIMARY KEY,
    chat TEXT NOT NULL,
    at INTEGER NOT NULL,
    sealed BLOB NOT NULL
  ) STRICT, WITHOUT ROWID;
  CREATE INDEX sent_by_time ON sent(at);
  ''',
  '''
  CREATE TABLE with_file(
    seq INTEGER PRIMARY KEY AUTOINCREMENT,
    id TEXT NOT NULL UNIQUE
  ) STRICT;
  ''',
];

/// Everything that belongs to one link, for forgetting it.
const List<String> whatsAppTables = [
  'facts',
  'prekeys',
  'signed_prekeys',
  'sessions',
  'identities',
  'group_keys',
  'group_key_holders',
  'lid_map',
  'devices',
  'trust_tokens',
  'groups',
  'inbox',
  'with_file',
  'sent',
];
