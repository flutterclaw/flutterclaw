import 'package:sqlite3/sqlite3.dart';

/// What must not be lost with a damaged file, parents first. The rest is only
/// remembered and comes back from the machines.
const List<String> preciousTables = [
  'machines',
  'machine_keys',
  'births',
  'outbox',
  'outbox_files',
  'drafts',
];

/// Tables with something of one machine in the column `machine_id`, apart from
/// the ones only the fleet writes to.
const List<String> rememberedTables = ['facts', 'chats', 'pages', 'drafts'];

/// Brings the database to the present form. One that is newer than this app is
/// reported like a damaged one, because nothing in it can be relied on.
void migrateClientDb(Database db) {
  final current = db.select('PRAGMA user_version').first.columnAt(0) as int;
  if (current > _migrations.length) {
    throw SqliteException(
      extendedResultCode: 26,
      message: 'client.db was written by a newer version of the app',
    );
  }
  for (var version = current; version < _migrations.length; version++) {
    db.execute('BEGIN IMMEDIATE');
    try {
      db
        ..execute(_migrations[version])
        ..execute('PRAGMA user_version = ${version + 1}')
        ..execute('COMMIT');
    } catch (_) {
      if (!db.autocommit) db.execute('ROLLBACK');
      rethrow;
    }
  }
}

const List<String> _migrations = [
  '''
  CREATE TABLE machines(
    id TEXT PRIMARY KEY,
    kind TEXT NOT NULL,
    address TEXT NOT NULL,
    name TEXT,
    added_at INTEGER NOT NULL,
    position INTEGER NOT NULL,
    -- 'joining' while somebody signs in for the first time, then 'known', and
    -- 'leaving' until everything of it is deleted.
    state TEXT NOT NULL
  ) STRICT, WITHOUT ROWID;

  -- Names of the entries in the keychain, which cannot be listed there.
  CREATE TABLE machine_keys(
    machine_id TEXT NOT NULL,
    name TEXT NOT NULL,
    PRIMARY KEY(machine_id, name)
  ) STRICT, WITHOUT ROWID;

  CREATE TABLE facts(
    machine_id TEXT NOT NULL,
    name TEXT NOT NULL,
    value TEXT NOT NULL,
    PRIMARY KEY(machine_id, name)
  ) STRICT, WITHOUT ROWID;

  CREATE TABLE chats(
    machine_id TEXT NOT NULL,
    agent_id TEXT NOT NULL,
    chat_id TEXT NOT NULL,
    title TEXT,
    preview TEXT,
    origin TEXT NOT NULL,
    channel TEXT,
    -- Epoch microseconds, as everywhere in this file.
    active_at INTEGER,
    is_pinned INTEGER NOT NULL,
    is_archived INTEGER NOT NULL,
    is_unread INTEGER NOT NULL,
    -- Title and preview in the form in which words are looked for.
    words TEXT NOT NULL,
    PRIMARY KEY(machine_id, agent_id, chat_id)
  ) STRICT;
  CREATE INDEX chats_in_order
    ON chats(machine_id, is_archived, is_pinned DESC, active_at DESC);

  CREATE TABLE pages(
    machine_id TEXT NOT NULL,
    agent_id TEXT NOT NULL,
    chat_id TEXT NOT NULL,
    facts TEXT NOT NULL,
    looked_at INTEGER NOT NULL,
    -- One JSON object per line.
    content BLOB NOT NULL,
    PRIMARY KEY(machine_id, agent_id, chat_id)
  ) STRICT;
  CREATE INDEX pages_by_look ON pages(looked_at);

  CREATE TABLE drafts(
    machine_id TEXT NOT NULL,
    agent_id TEXT NOT NULL,
    chat_id TEXT NOT NULL,
    text TEXT NOT NULL,
    files TEXT NOT NULL,
    PRIMARY KEY(machine_id, agent_id, chat_id)
  ) STRICT, WITHOUT ROWID;

  -- Chats that began on this phone, under a temporary id.
  CREATE TABLE births(
    machine_id TEXT NOT NULL,
    agent_id TEXT NOT NULL,
    temporary_id TEXT NOT NULL,
    -- Creates the chat once, however often the machine is asked.
    request_id TEXT NOT NULL,
    -- The id the machine gave it.
    chat_id TEXT,
    has_arrived INTEGER NOT NULL,
    created_at INTEGER NOT NULL,
    PRIMARY KEY(machine_id, agent_id, temporary_id)
  ) STRICT, WITHOUT ROWID;

  CREATE TABLE outbox(
    seq INTEGER PRIMARY KEY AUTOINCREMENT,
    id TEXT NOT NULL UNIQUE,
    machine_id TEXT NOT NULL,
    agent_id TEXT NOT NULL,
    chat_id TEXT NOT NULL,
    text TEXT NOT NULL,
    mode TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    -- When the user last wanted it to be sent.
    wanted_at INTEGER NOT NULL,
    -- It was handed over, and nobody knows whether it arrived.
    may_have_left INTEGER NOT NULL,
    -- Why it is not sent any more.
    trouble TEXT
  ) STRICT;

  CREATE TABLE outbox_files(
    message_id TEXT NOT NULL,
    position INTEGER NOT NULL,
    file TEXT NOT NULL,
    -- Name of the copy in the directory of the outbox.
    copy TEXT,
    -- What the machine returned for the uploaded file.
    receipt TEXT,
    PRIMARY KEY(message_id, position)
  ) STRICT, WITHOUT ROWID;
  ''',
  '''
  -- A question of the machine that the user agreed to for this message.
  ALTER TABLE outbox ADD COLUMN agreed_to TEXT;
  -- When the last turn ended in a failure.
  ALTER TABLE chats ADD COLUMN failed_at INTEGER;
  ''',
  '''
  -- The owner of its keys in machine_keys. Null for the machine itself.
  ALTER TABLE machines ADD COLUMN key_id TEXT;
  ''',
  '''
  -- The answer also goes to the messenger that the chat belongs to.
  ALTER TABLE outbox ADD COLUMN is_shared INTEGER NOT NULL DEFAULT 0;
  ''',
];
