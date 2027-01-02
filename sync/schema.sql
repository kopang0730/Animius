CREATE TABLE IF NOT EXISTS libraries (
  account TEXT PRIMARY KEY NOT NULL CHECK(length(account) = 64),
  revision INTEGER NOT NULL DEFAULT 0,
  ciphertext BLOB
);

-- Only provisioned accounts may own an extended library. Keep v1 rows intact.
CREATE TABLE IF NOT EXISTS library_extensions (
  account TEXT PRIMARY KEY NOT NULL REFERENCES libraries(account) ON DELETE CASCADE,
  revision INTEGER NOT NULL,
  ciphertext BLOB NOT NULL
);
