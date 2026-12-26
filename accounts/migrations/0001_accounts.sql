-- Everything the sign-in service knows. No name, no place, no report.

CREATE TABLE accounts (
  id      TEXT PRIMARY KEY,           -- "acct:…", all that others ever see
  since   TEXT NOT NULL,
  blocked INTEGER NOT NULL DEFAULT 0
);

-- How somebody gets in. The email address is for reaching them, and for
-- tracing a fake. It never decides who somebody is: two of these with the same
-- address stay two accounts, because Facebook doesn't promise it checked it.
CREATE TABLE ways (
  provider TEXT NOT NULL,
  subject  TEXT NOT NULL,             -- their number for the person
  account  TEXT NOT NULL,
  email    TEXT,
  PRIMARY KEY (provider, subject)
);
CREATE INDEX ways_of_account ON ways (account);

-- A device is its key. The row stays after signing out, so that a key can
-- never move to another account and take the reports made with it along.
CREATE TABLE devices (
  key     TEXT PRIMARY KEY,
  account TEXT NOT NULL,
  name    TEXT NOT NULL,
  since   TEXT NOT NULL,
  seen    TEXT NOT NULL,
  out     INTEGER NOT NULL DEFAULT 0  -- signed out
);
CREATE INDEX devices_of_account ON devices (account, out, seen);

-- What is left of a blocked account that was deleted: a fingerprint of the way
-- in, so that deleting isn't a way round a block.
CREATE TABLE barred (
  mark TEXT PRIMARY KEY
);
