-- V049：WebAuthn 凭证与 MFA 挑战。
-- 挑战绑定用户、受众、用途与账号安全版本，有效期 5 分钟，最多 5 次尝试。

CREATE TABLE auth.webauthn_credentials (
    id            BIGINT GENERATED ALWAYS AS IDENTITY,
    user_id       BIGINT      NOT NULL REFERENCES auth.users (id) ON DELETE RESTRICT,
    credential_id BYTEA       NOT NULL,
    public_key    BYTEA       NOT NULL,
    sign_count    BIGINT      NOT NULL DEFAULT 0,
    transports    TEXT[],
    label         TEXT        NOT NULL,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    last_used_at  TIMESTAMPTZ,
    revoked_at    TIMESTAMPTZ,
    CONSTRAINT pk_webauthn_credentials PRIMARY KEY (id),
    CONSTRAINT uq_webauthn_credential_id UNIQUE (credential_id),
    CONSTRAINT ck_webauthn_credential_id CHECK (octet_length(credential_id) BETWEEN 1 AND 1023),
    CONSTRAINT ck_webauthn_public_key CHECK (octet_length(public_key) BETWEEN 1 AND 4096),
    CONSTRAINT ck_webauthn_sign_count CHECK (sign_count >= 0),
    CONSTRAINT ck_webauthn_label CHECK (char_length(btrim(label)) BETWEEN 1 AND 100)
);
CREATE INDEX idx_webauthn_credentials_user ON auth.webauthn_credentials (user_id);

CREATE TABLE auth.mfa_challenges (
    id               BIGINT GENERATED ALWAYS AS IDENTITY,
    user_id          BIGINT      NOT NULL REFERENCES auth.users (id) ON DELETE CASCADE,
    purpose          TEXT        NOT NULL,
    audience         TEXT        NOT NULL,
    security_version BIGINT      NOT NULL,
    ticket_hash      BYTEA       NOT NULL,
    challenge        BYTEA       NOT NULL,
    expires_at       TIMESTAMPTZ NOT NULL,
    consumed_at      TIMESTAMPTZ,
    consumed_reason  TEXT,
    attempts         INTEGER     NOT NULL DEFAULT 0,
    max_attempts     INTEGER     NOT NULL DEFAULT 5,
    created_at       TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_mfa_challenges PRIMARY KEY (id),
    CONSTRAINT uq_mfa_challenge_ticket UNIQUE (ticket_hash),
    CONSTRAINT ck_mfa_challenge_purpose CHECK (purpose IN ('login', 'register', 'reauth')),
    CONSTRAINT ck_mfa_challenge_audience CHECK (audience IN ('platform', 'tenant')),
    CONSTRAINT ck_mfa_challenge_ticket CHECK (octet_length(ticket_hash) = 32),
    CONSTRAINT ck_mfa_challenge_value CHECK (octet_length(challenge) = 32),
    CONSTRAINT ck_mfa_challenge_expiry CHECK (expires_at > created_at),
    CONSTRAINT ck_mfa_challenge_attempts CHECK (attempts >= 0 AND max_attempts BETWEEN 1 AND 20),
    CONSTRAINT ck_mfa_challenge_consumed CHECK ((consumed_at IS NULL) = (consumed_reason IS NULL))
);
CREATE INDEX idx_mfa_challenges_user ON auth.mfa_challenges (user_id, created_at);
CREATE INDEX idx_mfa_challenges_expiry ON auth.mfa_challenges (expires_at);
CREATE UNIQUE INDEX uidx_mfa_challenges_active
    ON auth.mfa_challenges (user_id, purpose, audience)
    WHERE consumed_at IS NULL;

ALTER TABLE auth.webauthn_credentials OWNER TO db_owner;
ALTER TABLE auth.mfa_challenges OWNER TO db_owner;

GRANT SELECT, INSERT, UPDATE, DELETE ON auth.webauthn_credentials, auth.mfa_challenges
    TO auth_executor;
GRANT USAGE ON SEQUENCE auth.webauthn_credentials_id_seq, auth.mfa_challenges_id_seq
    TO auth_executor;
REVOKE ALL ON auth.webauthn_credentials, auth.mfa_challenges FROM PUBLIC;
