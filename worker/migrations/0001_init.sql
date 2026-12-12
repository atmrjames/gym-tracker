-- Workouts are stored whole as JSON (doc), with the fields Claude filters on pulled out into columns.
CREATE TABLE workouts (
  uid TEXT PRIMARY KEY,
  name TEXT NOT NULL DEFAULT '',
  status TEXT,
  source TEXT,
  started_at TEXT,
  ended_at TEXT,
  planned_for TEXT,
  session_rpe REAL,
  doc TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX workouts_started ON workouts (started_at);

-- One row per set, rebuilt from the doc on every write, for exercise history queries.
CREATE TABLE sets (
  uid TEXT PRIMARY KEY,
  workout_uid TEXT NOT NULL,
  day TEXT,
  exercise TEXT NOT NULL,
  block_order INTEGER,
  exercise_order INTEGER,
  set_order INTEGER,
  round_no INTEGER,
  kind TEXT,
  status TEXT,
  reps INTEGER,
  weight_kg REAL,
  reps_right INTEGER,
  weight_kg_right REAL,
  duration_s REAL,
  distance_m REAL,
  rpe REAL
);
CREATE INDEX sets_exercise ON sets (exercise COLLATE NOCASE, day);
CREATE INDEX sets_workout ON sets (workout_uid);

-- Apple Health activities (runs, walks, swims...) as the app reads them.
CREATE TABLE activities (
  uid TEXT PRIMARY KEY,
  kind TEXT,
  name TEXT,
  date TEXT,
  minutes REAL,
  km REAL,
  effort REAL,
  doc TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX activities_date ON activities (date);

CREATE TABLE context (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  markdown TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

-- Plans Claude writes, in the app's plan CSV format, until the app imports or dismisses them.
CREATE TABLE plans (
  plan_id TEXT PRIMARY KEY,
  name TEXT,
  workout_date TEXT,
  csv TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'pending',
  note TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

-- Every edit Claude makes to a logged workout, with before and after, so the app can apply and undo it.
CREATE TABLE changes (
  seq INTEGER PRIMARY KEY AUTOINCREMENT,
  created_at TEXT NOT NULL,
  workout_uid TEXT NOT NULL,
  target TEXT NOT NULL,
  target_key TEXT NOT NULL,
  op TEXT NOT NULL,
  before TEXT,
  after TEXT,
  reason TEXT,
  undoes INTEGER,
  acked INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX changes_workout ON changes (workout_uid, acked);
