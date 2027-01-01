CREATE TABLE IF NOT EXISTS libraries (
  account TEXT PRIMARY KEY NOT NULL CHECK(length(account) = 64),
  revision INTEGER NOT NULL DEFAULT 0,
  ciphertext BLOB
);
