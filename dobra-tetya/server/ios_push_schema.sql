CREATE TABLE IF NOT EXISTS ios_push_binding (
 token_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL PRIMARY KEY,
 user_id BIGINT UNSIGNED NOT NULL,
 state ENUM('prepared','bound','revoked') NOT NULL DEFAULT 'prepared',
 receipt_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
 revoked_at DATETIME NULL,
 updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
 KEY idx_ios_push_user (user_id)
) ENGINE=InnoDB;
