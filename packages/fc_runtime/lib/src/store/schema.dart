/// Statements that bring a database from one version to the next. Entry `n`
/// upgrades version `n` to `n + 1`. Never edit an entry that was released: add
/// another one.
///
/// Where a column means the same as in the `state.db` of Hermes, it has the
/// same name.
const List<List<String>> migrations = [
  _v1, _v2, _v3, _v4, _v5, _v6, _v7, _v8, _v9, _v10, //
];

const List<String> _v1 = [
  '''
CREATE TABLE state_meta (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
) WITHOUT ROWID''',
  '''
CREATE TABLE runtime_epoch (
  singleton INTEGER PRIMARY KEY CHECK (singleton = 1),
  epoch INTEGER NOT NULL,
  instance_id TEXT NOT NULL,
  started_at REAL NOT NULL,
  clean_shutdown INTEGER NOT NULL DEFAULT 0
)''',
  // In every table the columns that queries filter by come before long text:
  // SQLite has to read a row up to the last column it needs.
  //
  // System prompts are frozen per session; most sessions of an agent share one.
  '''
CREATE TABLE system_prompts (
  hash TEXT PRIMARY KEY,
  stable TEXT NOT NULL,
  context TEXT NOT NULL
) WITHOUT ROWID''',
  '''
CREATE TABLE sessions (
  row INTEGER PRIMARY KEY,
  id TEXT NOT NULL UNIQUE,
  profile_name TEXT NOT NULL,
  source TEXT NOT NULL,
  session_key TEXT,
  chat_id TEXT,
  chat_type TEXT,
  thread_id TEXT,
  display_name TEXT,
  title TEXT,
  title_source TEXT,
  preview TEXT NOT NULL DEFAULT '',
  model TEXT,
  reasoning_effort TEXT,
  options TEXT NOT NULL DEFAULT '{}',
  system_prompt_hash TEXT REFERENCES system_prompts(hash),
  tool_names TEXT,
  agent_digest TEXT,
  memory_digest TEXT,
  todos TEXT,
  cwd TEXT,
  project_id TEXT,
  parent_session_id TEXT,
  root_session_id TEXT,
  next_session_id TEXT,
  started_at REAL NOT NULL,
  last_activity_at REAL NOT NULL,
  last_reply_at REAL,
  last_read_at REAL,
  marked_unread INTEGER NOT NULL DEFAULT 0,
  ended_at REAL,
  end_reason TEXT,
  turn_started_at REAL,
  queue_held INTEGER NOT NULL DEFAULT 0,
  message_count INTEGER NOT NULL DEFAULT 0,
  tool_call_count INTEGER NOT NULL DEFAULT 0,
  api_call_count INTEGER NOT NULL DEFAULT 0,
  input_tokens INTEGER NOT NULL DEFAULT 0,
  output_tokens INTEGER NOT NULL DEFAULT 0,
  cache_read_tokens INTEGER NOT NULL DEFAULT 0,
  cache_write_tokens INTEGER NOT NULL DEFAULT 0,
  reasoning_tokens INTEGER NOT NULL DEFAULT 0,
  context_tokens INTEGER NOT NULL DEFAULT 0,
  estimated_cost_usd REAL,
  pinned INTEGER NOT NULL DEFAULT 0,
  archived INTEGER NOT NULL DEFAULT 0,
  hidden INTEGER NOT NULL DEFAULT 0,
  runtime_revision INTEGER NOT NULL DEFAULT 1,
  runtime_generation INTEGER NOT NULL DEFAULT 0,
  created_by TEXT NOT NULL,
  create_request_id TEXT NOT NULL,
  create_digest TEXT NOT NULL,
  UNIQUE (created_by, create_request_id)
)''',
  'CREATE INDEX sessions_activity ON sessions(last_activity_at, id)',
  'CREATE INDEX sessions_started ON sessions(started_at, id)',
  'CREATE INDEX sessions_parent ON sessions(parent_session_id) '
      'WHERE parent_session_id IS NOT NULL',
  'CREATE INDEX sessions_next ON sessions(next_session_id) '
      'WHERE next_session_id IS NOT NULL',
  'CREATE INDEX sessions_prompt ON sessions(system_prompt_hash)',
  // A key routes to one live session. A reset ends it and starts another.
  'CREATE UNIQUE INDEX sessions_live_key ON sessions(session_key) '
      'WHERE session_key IS NOT NULL AND ended_at IS NULL',
  '''
CREATE TABLE messages (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
  role TEXT NOT NULL CHECK (role IN ('user', 'assistant', 'tool', 'system')),
  active INTEGER NOT NULL DEFAULT 1,
  compacted INTEGER NOT NULL DEFAULT 0,
  position REAL,
  turn_id TEXT,
  timestamp REAL NOT NULL,
  display_kind TEXT,
  submission_id TEXT,
  platform_message_id TEXT,
  author_name TEXT,
  tool_call_id TEXT,
  tool_name TEXT,
  is_error INTEGER NOT NULL DEFAULT 0,
  effect_disposition TEXT,
  finish_reason TEXT,
  model TEXT,
  usage TEXT,
  api_media INTEGER NOT NULL DEFAULT 1,
  media TEXT,
  content TEXT NOT NULL DEFAULT '',
  api_content TEXT,
  tool_calls TEXT,
  reasoning TEXT,
  replay TEXT,
  display_text TEXT,
  display_metadata TEXT
)''',
  // Messages are ordered by id, except for summaries, which take the place of
  // the messages they replace.
  'CREATE INDEX messages_order ON messages('
      'session_id, COALESCE(position, id), active, compacted)',
  'CREATE INDEX messages_turn '
      'ON messages(session_id, turn_id, COALESCE(position, id)) '
      'WHERE turn_id IS NOT NULL',
  'CREATE INDEX messages_platform_id '
      'ON messages(session_id, platform_message_id) '
      'WHERE platform_message_id IS NOT NULL',
  'CREATE INDEX messages_media ON messages(id) WHERE media IS NOT NULL',
  '''
CREATE TABLE session_admissions (
  seq INTEGER PRIMARY KEY AUTOINCREMENT,
  admission_id TEXT NOT NULL UNIQUE,
  request_id TEXT NOT NULL,
  principal_id TEXT NOT NULL,
  principal_json TEXT NOT NULL,
  target_session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
  profile_name TEXT NOT NULL,
  status TEXT NOT NULL
    CHECK (status IN ('queued', 'started', 'unknown', 'terminal')),
  outcome TEXT,
  owner_epoch INTEGER NOT NULL,
  generation INTEGER,
  turn_id TEXT,
  priority INTEGER NOT NULL DEFAULT 0,
  attempts INTEGER NOT NULL DEFAULT 0,
  resumes INTEGER NOT NULL DEFAULT 0,
  suspended INTEGER NOT NULL DEFAULT 0,
  created_at REAL NOT NULL,
  started_at REAL,
  finished_at REAL,
  notes TEXT,
  payload_json TEXT NOT NULL,
  UNIQUE (principal_id, target_session_id, request_id)
)''',
  'CREATE INDEX admissions_of_session ON session_admissions('
      'target_session_id, status, priority DESC, seq)',
  'CREATE INDEX admissions_by_status '
      'ON session_admissions(status, target_session_id)',
  // A row exists while a tool runs. After a crash it tells calls that may have
  // had effects from calls that never began.
  '''
CREATE TABLE tool_starts (
  admission_id TEXT NOT NULL
    REFERENCES session_admissions(admission_id) ON DELETE CASCADE,
  call_id TEXT NOT NULL,
  tool_name TEXT NOT NULL,
  has_effects INTEGER NOT NULL,
  started_at REAL NOT NULL,
  PRIMARY KEY (admission_id, call_id)
) WITHOUT ROWID''',
  '''
CREATE TABLE subagents (
  id TEXT PRIMARY KEY,
  parent_session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
  parent_turn_id TEXT,
  parent_principal TEXT NOT NULL,
  deliver TEXT,
  session_id TEXT NOT NULL UNIQUE REFERENCES sessions(id) ON DELETE CASCADE,
  status TEXT NOT NULL,
  reported INTEGER NOT NULL DEFAULT 0,
  created_at REAL NOT NULL,
  goal TEXT NOT NULL,
  result TEXT NOT NULL DEFAULT ''
)''',
  'CREATE INDEX subagents_parent ON subagents(parent_session_id)',
  // The same words as in the query, or SQLite does not use it.
  'CREATE INDEX subagents_open ON subagents(created_at) '
      "WHERE status IN ('queued', 'running') OR reported = 0",
  '''
CREATE TABLE mutation_receipts (
  principal_id TEXT NOT NULL,
  session_id TEXT NOT NULL,
  request_id TEXT NOT NULL,
  digest TEXT NOT NULL,
  receipt_json TEXT NOT NULL,
  created_at REAL NOT NULL,
  PRIMARY KEY (principal_id, session_id, request_id)
) WITHOUT ROWID''',
  '''
CREATE TABLE attachments (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  mime_type TEXT NOT NULL,
  path TEXT NOT NULL,
  sha256 TEXT NOT NULL,
  bytes INTEGER NOT NULL,
  created_at REAL NOT NULL
) WITHOUT ROWID''',
  // With a row id: messages stored in the same instant are sent in the order
  // in which they were stored.
  '''
CREATE TABLE deliveries (
  id TEXT PRIMARY KEY,
  session_id TEXT,
  admission_id TEXT,
  channel TEXT NOT NULL,
  status TEXT NOT NULL
    CHECK (status IN ('pending', 'sending', 'sent', 'failed', 'unknown')),
  attempts INTEGER NOT NULL DEFAULT 0,
  next_attempt_at REAL,
  external_ids TEXT,
  created_at REAL NOT NULL,
  updated_at REAL NOT NULL,
  error TEXT,
  message_json TEXT NOT NULL
)''',
  'CREATE INDEX deliveries_by_status ON deliveries(status, created_at)',
  '''
CREATE TABLE cron_jobs (
  id TEXT PRIMARY KEY,
  profile_name TEXT NOT NULL,
  name TEXT NOT NULL,
  prompt TEXT NOT NULL,
  schedule TEXT NOT NULL,
  state TEXT NOT NULL DEFAULT 'active',
  deliver TEXT,
  model TEXT,
  reasoning_effort TEXT,
  toolsets TEXT,
  skills TEXT NOT NULL DEFAULT '[]',
  repeat_limit INTEGER,
  run_count INTEGER NOT NULL DEFAULT 0,
  failure_streak INTEGER NOT NULL DEFAULT 0,
  next_run_at REAL,
  last_run_at REAL,
  last_status TEXT,
  last_error TEXT,
  last_session_id TEXT,
  origin_session_id TEXT,
  created_at REAL NOT NULL,
  revision INTEGER NOT NULL DEFAULT 1
) WITHOUT ROWID''',
  '''
CREATE TABLE cron_runs (
  id TEXT PRIMARY KEY,
  job_id TEXT NOT NULL REFERENCES cron_jobs(id) ON DELETE CASCADE,
  request_id TEXT NOT NULL,
  scheduled_for REAL NOT NULL,
  is_manual INTEGER NOT NULL DEFAULT 0,
  status TEXT NOT NULL,
  started_at REAL,
  ended_at REAL,
  session_id TEXT,
  summary TEXT,
  error TEXT,
  UNIQUE (job_id, request_id)
) WITHOUT ROWID''',
  'CREATE INDEX cron_runs_recent ON cron_runs(job_id, scheduled_for DESC)',
  '''
CREATE TABLE approval_rules (
  id TEXT PRIMARY KEY,
  profile_name TEXT NOT NULL,
  tool_name TEXT NOT NULL,
  scope TEXT NOT NULL,
  label TEXT NOT NULL,
  created_at REAL NOT NULL,
  last_used_at REAL,
  UNIQUE (profile_name, tool_name, scope)
) WITHOUT ROWID''',
  '''
CREATE TABLE usage_daily (
  day TEXT NOT NULL,
  profile_name TEXT NOT NULL,
  model TEXT NOT NULL,
  source TEXT NOT NULL,
  api_call_count INTEGER NOT NULL DEFAULT 0,
  input_tokens INTEGER NOT NULL DEFAULT 0,
  output_tokens INTEGER NOT NULL DEFAULT 0,
  cache_read_tokens INTEGER NOT NULL DEFAULT 0,
  cache_write_tokens INTEGER NOT NULL DEFAULT 0,
  reasoning_tokens INTEGER NOT NULL DEFAULT 0,
  estimated_cost_usd REAL,
  PRIMARY KEY (day, profile_name, model, source)
) WITHOUT ROWID''',
  ..._search,
];

/// Two indexes over the messages: words, and trigrams for languages written
/// without spaces. Both read their text through a view, so that what a trigger
/// deletes is always exactly what was inserted.
const List<String> _search = [
  '''
CREATE VIEW messages_words AS
  SELECT id,
    CASE
      WHEN display_kind = 'hidden' OR role = 'system' THEN ''
      WHEN role = 'tool' THEN substr(content, 1, 8192)
      ELSE content
    END AS content
  FROM messages''',
  '''
CREATE VIEW messages_trigrams AS
  SELECT id,
    CASE
      WHEN display_kind = 'hidden' OR role NOT IN ('user', 'assistant') THEN ''
      ELSE content
    END AS content
  FROM messages''',
  '''
CREATE VIRTUAL TABLE messages_fts USING fts5(
  content,
  content = 'messages_words',
  content_rowid = 'id',
  tokenize = 'unicode61 remove_diacritics 2',
  prefix = '2 3'
)''',
  '''
CREATE VIRTUAL TABLE messages_fts_trigram USING fts5(
  content,
  content = 'messages_trigrams',
  content_rowid = 'id',
  tokenize = 'trigram'
)''',
  '''
CREATE TRIGGER messages_fts_insert AFTER INSERT ON messages BEGIN
  INSERT INTO messages_fts(rowid, content)
    SELECT id, content FROM messages_words WHERE id = new.id;
  INSERT INTO messages_fts_trigram(rowid, content)
    SELECT id, content FROM messages_trigrams WHERE id = new.id;
END''',
  '''
CREATE TRIGGER messages_fts_before_update
BEFORE UPDATE OF role, content, display_kind ON messages BEGIN
  INSERT INTO messages_fts(messages_fts, rowid, content)
    SELECT 'delete', id, content FROM messages_words WHERE id = old.id;
  INSERT INTO messages_fts_trigram(messages_fts_trigram, rowid, content)
    SELECT 'delete', id, content FROM messages_trigrams WHERE id = old.id;
END''',
  '''
CREATE TRIGGER messages_fts_after_update
AFTER UPDATE OF role, content, display_kind ON messages BEGIN
  INSERT INTO messages_fts(rowid, content)
    SELECT id, content FROM messages_words WHERE id = new.id;
  INSERT INTO messages_fts_trigram(rowid, content)
    SELECT id, content FROM messages_trigrams WHERE id = new.id;
END''',
  '''
CREATE TRIGGER messages_fts_delete BEFORE DELETE ON messages BEGIN
  INSERT INTO messages_fts(messages_fts, rowid, content)
    SELECT 'delete', id, content FROM messages_words WHERE id = old.id;
  INSERT INTO messages_fts_trigram(messages_fts_trigram, rowid, content)
    SELECT 'delete', id, content FROM messages_trigrams WHERE id = old.id;
END''',
  '''
CREATE VIRTUAL TABLE sessions_fts USING fts5(
  title,
  content = 'sessions',
  content_rowid = 'row',
  tokenize = 'unicode61 remove_diacritics 2'
)''',
  '''
CREATE TRIGGER sessions_fts_insert AFTER INSERT ON sessions BEGIN
  INSERT INTO sessions_fts(rowid, title) VALUES (new.row, new.title);
END''',
  '''
CREATE TRIGGER sessions_fts_update AFTER UPDATE OF title ON sessions BEGIN
  INSERT INTO sessions_fts(sessions_fts, rowid, title)
    VALUES ('delete', old.row, old.title);
  INSERT INTO sessions_fts(rowid, title) VALUES (new.row, new.title);
END''',
  '''
CREATE TRIGGER sessions_fts_delete AFTER DELETE ON sessions BEGIN
  INSERT INTO sessions_fts(sessions_fts, rowid, title)
    VALUES ('delete', old.row, old.title);
END''',
];

/// Who changed a routine, which results nobody has read, and permissions for
/// one routine.
const List<String> _v2 = [
  'ALTER TABLE cron_jobs ADD COLUMN changed_by TEXT',
  "ALTER TABLE cron_jobs ADD COLUMN changed_by_label TEXT NOT NULL DEFAULT ''",
  'ALTER TABLE cron_jobs ADD COLUMN changed_at REAL',
  'ALTER TABLE cron_runs ADD COLUMN unread INTEGER NOT NULL DEFAULT 0',
  'CREATE INDEX cron_runs_unread ON cron_runs(job_id) WHERE unread = 1',
  'CREATE INDEX cron_runs_by_session ON cron_runs(session_id)',
  'ALTER TABLE approval_rules RENAME TO approval_rules_v1',
  '''
CREATE TABLE approval_rules (
  id TEXT PRIMARY KEY,
  profile_name TEXT NOT NULL,
  job_id TEXT REFERENCES cron_jobs(id) ON DELETE CASCADE,
  tool_name TEXT NOT NULL,
  scope TEXT NOT NULL,
  label TEXT NOT NULL,
  created_at REAL NOT NULL,
  last_used_at REAL
) WITHOUT ROWID''',
  '''
CREATE UNIQUE INDEX approval_rules_once
  ON approval_rules(profile_name, tool_name, scope, IFNULL(job_id, ''))''',
  '''
INSERT INTO approval_rules
  (id, profile_name, tool_name, scope, label, created_at, last_used_at)
  SELECT id, profile_name, tool_name, scope, label, created_at, last_used_at
  FROM approval_rules_v1''',
  'DROP TABLE approval_rules_v1',
];

/// Routines that only the user starts had no schedule of their own: they were
/// paused ones for a 29th of February.
const List<String> _v3 = [
  '''
UPDATE cron_jobs SET schedule = '{"kind":"manual"}', state = 'active',
  next_run_at = NULL
  WHERE schedule LIKE '%"59 23 29 2 *"%' AND state IN ('active', 'paused')''',
];

/// Chats whose last turn failed, for lists that nobody watched at that moment.
const List<String> _v4 = ['ALTER TABLE sessions ADD COLUMN failed_at REAL'];

/// Routines that start because something happened: what has happened and waits
/// for its run, what was seen the last time, and the keys of webhooks as hashes.
/// `depth` counts how many routines set each other off before a run.
const List<String> _v5 = [
  'ALTER TABLE cron_runs ADD COLUMN depth INTEGER NOT NULL DEFAULT 0',
  '''
CREATE TABLE cron_events (
  id INTEGER PRIMARY KEY,
  job_id TEXT NOT NULL REFERENCES cron_jobs(id) ON DELETE CASCADE,
  event_key TEXT NOT NULL,
  happened_at REAL NOT NULL,
  depth INTEGER NOT NULL DEFAULT 0,
  run_id TEXT,
  source TEXT NOT NULL,
  headline TEXT NOT NULL,
  content TEXT NOT NULL,
  UNIQUE (job_id, event_key)
)''',
  'CREATE INDEX cron_events_waiting ON cron_events(job_id) '
      'WHERE run_id IS NULL',
  'CREATE INDEX cron_events_by_run ON cron_events(run_id)',
  '''
CREATE TABLE cron_watches (
  job_id TEXT PRIMARY KEY REFERENCES cron_jobs(id) ON DELETE CASCADE,
  looked_at REAL,
  changed_at REAL,
  failures INTEGER NOT NULL DEFAULT 0,
  failing_since REAL,
  problem TEXT,
  limited_until REAL,
  hook_hash TEXT,
  marks TEXT,
  content TEXT
)''',
];

/// Routines for which an agent has named a toolset. Its tool wrote the ordinary
/// ones next to it, all eight, and nobody else does. That took away the web and
/// the phone, which `all` leaves to a routine.
const List<String> _v6 = [
  '''
UPDATE cron_jobs SET toolsets = json_insert(toolsets, '\$[#]', 'all')
  WHERE json_valid(toolsets) AND 8 = (
    SELECT COUNT(DISTINCT value) FROM json_each(toolsets)
    WHERE value IN ('files', 'memory', 'skills', 'planning', 'terminal',
      'media', 'automation', 'discovery'))
  AND NOT EXISTS (SELECT 1 FROM json_each(toolsets) WHERE value = 'all')''',
];

/// Reminders that come as messages in the chat where they were asked for.
const List<String> _v7 = [
  '''
CREATE TABLE chat_reminders (
  id TEXT PRIMARY KEY,
  agent_id TEXT NOT NULL,
  session_id TEXT,
  channel TEXT NOT NULL,
  chat_id TEXT NOT NULL,
  thread_id TEXT,
  title TEXT NOT NULL,
  body TEXT NOT NULL DEFAULT '',
  schedule TEXT NOT NULL,
  next_at REAL NOT NULL,
  is_silent INTEGER NOT NULL DEFAULT 0,
  created_at REAL NOT NULL
)''',
];

/// Runs of routines that have told somebody something, so that the next one
/// finds them behind any number of silent ones. What a run of before this has
/// told with a tool is known only to its chat.
const List<String> _v8 = [
  'ALTER TABLE cron_runs ADD COLUMN told INTEGER NOT NULL DEFAULT 0',
  "UPDATE cron_runs SET told = 1 WHERE status = 'ok' AND summary IS NOT NULL",
  'CREATE INDEX cron_runs_told ON cron_runs(job_id, scheduled_for DESC) '
      'WHERE told = 1',
];

/// What was answered in a messenger was read there, and left its chat unread
/// in the app. Chats that somebody has marked stay so.
const List<String> _v9 = [
  '''
UPDATE sessions SET last_read_at = last_reply_at
  WHERE marked_unread = 0 AND last_reply_at > COALESCE(last_read_at, 0)
  AND source IN ('whatsapp', 'telegram', 'signal', 'discord', 'slack')''',
];

/// The conversation that started a run by hand and wants to hear how it went,
/// until it has.
const List<String> _v10 = [
  'ALTER TABLE cron_runs ADD COLUMN asked_in TEXT',
  'ALTER TABLE cron_runs ADD COLUMN asked_json TEXT',
  'CREATE INDEX cron_runs_asked ON cron_runs(asked_in) '
      'WHERE asked_in IS NOT NULL',
];
