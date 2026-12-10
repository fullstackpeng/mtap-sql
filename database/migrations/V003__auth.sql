-- V003：全局账号、身份标识、凭证、会话与安全事件。账号表无 tenant_id。

CREATE TABLE auth.users (
    id                BIGINT GENERATED ALWAYS AS IDENTITY,
    display_name      TEXT        NOT NULL,
    status            TEXT        NOT NULL DEFAULT 'pending',
    security_version  BIGINT      NOT NULL DEFAULT 1,
    created_at        TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at        TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    closed_at         TIMESTAMPTZ,
    CONSTRAINT pk_users PRIMARY KEY (id),
    CONSTRAINT ck_users_status CHECK (status IN ('pending', 'active', 'disabled', 'closed')),
    CONSTRAINT ck_users_display_name CHECK (char_length(btrim(display_name)) BETWEEN 1 AND 100),
    CONSTRAINT ck_users_security_version CHECK (security_version > 0),
    CONSTRAINT ck_users_closed_at CHECK ((status = 'closed') = (closed_at IS NOT NULL))
);

CREATE TABLE auth.identities (
    id               BIGINT GENERATED ALWAYS AS IDENTITY,
    user_id          BIGINT      NOT NULL REFERENCES auth.users (id) ON DELETE RESTRICT,
    kind             TEXT        NOT NULL,
    value            TEXT        NOT NULL,
    normalized_value TEXT        NOT NULL,
    verified_at      TIMESTAMPTZ,
    created_at       TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at       TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_identities PRIMARY KEY (id),
    CONSTRAINT ck_identities_kind CHECK (kind IN ('username', 'email', 'phone')),
    CONSTRAINT uq_identities_kind_value UNIQUE (kind, normalized_value),
    CONSTRAINT uq_identities_user_kind UNIQUE (user_id, kind)
);

CREATE TABLE auth.password_credentials (
    user_id      BIGINT PRIMARY KEY REFERENCES auth.users (id) ON DELETE RESTRICT,
    password_hash TEXT  NOT NULL,
    changed_at   TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp()
);

CREATE TABLE auth.sessions (
    id                 BIGINT GENERATED ALWAYS AS IDENTITY,
    user_id            BIGINT      NOT NULL REFERENCES auth.users (id) ON DELETE RESTRICT,
    audience           TEXT        NOT NULL,
    security_version   BIGINT      NOT NULL,
    access_token_hash  BYTEA       NOT NULL,
    access_expires_at  TIMESTAMPTZ NOT NULL,
    authenticated_at   TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    mfa_verified_at    TIMESTAMPTZ,
    created_at         TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    last_seen_at       TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    idle_expires_at    TIMESTAMPTZ NOT NULL,
    expires_at         TIMESTAMPTZ NOT NULL,
    revoked_at         TIMESTAMPTZ,
    revoke_reason      TEXT,
    ip_address         INET,
    user_agent         TEXT,
    CONSTRAINT pk_sessions PRIMARY KEY (id),
    CONSTRAINT ck_sessions_audience CHECK (audience IN ('platform', 'tenant')),
    CONSTRAINT ck_sessions_access_hash CHECK (octet_length(access_token_hash) = 32),
    CONSTRAINT ck_sessions_revoke CHECK ((revoked_at IS NULL) = (revoke_reason IS NULL)),
    CONSTRAINT ck_sessions_expiry CHECK (expires_at > created_at AND idle_expires_at > created_at)
);
CREATE UNIQUE INDEX uq_sessions_access_hash ON auth.sessions (access_token_hash);
CREATE INDEX idx_sessions_user_revoked ON auth.sessions (user_id, revoked_at);
CREATE INDEX idx_sessions_expires_at ON auth.sessions (expires_at);

CREATE TABLE auth.refresh_tokens (
    id          BIGINT GENERATED ALWAYS AS IDENTITY,
    session_id  BIGINT      NOT NULL REFERENCES auth.sessions (id) ON DELETE RESTRICT,
    token_hash  BYTEA       NOT NULL,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    expires_at  TIMESTAMPTZ NOT NULL,
    consumed_at TIMESTAMPTZ,
    CONSTRAINT pk_refresh_tokens PRIMARY KEY (id),
    CONSTRAINT ck_refresh_token_hash CHECK (octet_length(token_hash) = 32),
    CONSTRAINT ck_refresh_token_expiry CHECK (expires_at > created_at)
);
CREATE UNIQUE INDEX uq_refresh_tokens_hash ON auth.refresh_tokens (token_hash);
CREATE UNIQUE INDEX uidx_refresh_tokens_active ON auth.refresh_tokens (session_id) WHERE consumed_at IS NULL;

CREATE TABLE audit.security_events (
    id          BIGINT GENERATED ALWAYS AS IDENTITY,
    user_id     BIGINT,
    session_id  BIGINT,
    event_type  TEXT        NOT NULL,
    outcome     TEXT        NOT NULL,
    audience    TEXT,
    request_id  UUID,
    ip_address  INET,
    details     JSONB       NOT NULL DEFAULT '{}'::JSONB,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT pk_security_events PRIMARY KEY (id),
    CONSTRAINT ck_security_events_outcome CHECK (outcome IN ('success', 'failure', 'denied')),
    CONSTRAINT ck_security_events_audience CHECK (audience IS NULL OR audience IN ('platform', 'tenant'))
);
CREATE INDEX idx_security_events_user_created ON audit.security_events (user_id, created_at);
CREATE INDEX idx_security_events_type_created ON audit.security_events (event_type, created_at);

CREATE TRIGGER trg_users_set_updated_at
    BEFORE UPDATE ON auth.users
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();
CREATE TRIGGER trg_identities_set_updated_at
    BEFORE UPDATE ON auth.identities
    FOR EACH ROW EXECUTE FUNCTION common.tf_set_updated_at();

ALTER TABLE auth.users OWNER TO db_owner;
ALTER TABLE auth.identities OWNER TO db_owner;
ALTER TABLE auth.password_credentials OWNER TO db_owner;
ALTER TABLE auth.sessions OWNER TO db_owner;
ALTER TABLE auth.refresh_tokens OWNER TO db_owner;
ALTER TABLE audit.security_events OWNER TO db_owner;
