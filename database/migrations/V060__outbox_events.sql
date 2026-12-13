-- V060：事务 Outbox 与独立邮件 Worker 基础表。

CREATE TABLE system.outbox_events (
    id              BIGINT GENERATED ALWAYS AS IDENTITY,
    event_id        UUID        NOT NULL,
    event_type      TEXT        NOT NULL,
    dedupe_key      TEXT        NOT NULL,
    payload         JSONB       NOT NULL,
    status          TEXT        NOT NULL DEFAULT 'pending',
    available_at    TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    attempt_count   INTEGER     NOT NULL DEFAULT 0,
    max_attempts    INTEGER     NOT NULL DEFAULT 8,
    lease_token     UUID,
    lease_until     TIMESTAMPTZ,
    last_error_code TEXT,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    finished_at     TIMESTAMPTZ,
    CONSTRAINT pk_outbox_events PRIMARY KEY (id),
    CONSTRAINT uq_outbox_events_event_id UNIQUE (event_id),
    CONSTRAINT uq_outbox_events_dedupe UNIQUE (event_type, dedupe_key),
    CONSTRAINT ck_outbox_events_status
        CHECK (status IN ('pending', 'processing', 'succeeded', 'dead')),
    CONSTRAINT ck_outbox_events_attempts
        CHECK (attempt_count >= 0 AND max_attempts > 0),
    CONSTRAINT ck_outbox_events_payload CHECK (jsonb_typeof(payload) = 'object'),
    CONSTRAINT ck_outbox_events_lease CHECK (
        (status = 'processing' AND lease_token IS NOT NULL AND lease_until IS NOT NULL)
        OR (status <> 'processing' AND lease_token IS NULL AND lease_until IS NULL)
    ),
    CONSTRAINT ck_outbox_events_finished CHECK (
        (status IN ('succeeded', 'dead')) = (finished_at IS NOT NULL)
    )
);
CREATE INDEX idx_outbox_events_available
    ON system.outbox_events (available_at, id) WHERE status = 'pending';
CREATE INDEX idx_outbox_events_lease
    ON system.outbox_events (lease_until, id) WHERE status = 'processing';
CREATE INDEX idx_outbox_events_finished
    ON system.outbox_events (finished_at, id) WHERE status IN ('succeeded', 'dead');

CREATE TABLE system.outbox_attempts (
    id          BIGINT GENERATED ALWAYS AS IDENTITY,
    event_id    UUID        NOT NULL REFERENCES system.outbox_events (event_id) ON DELETE RESTRICT,
    attempt_no  INTEGER     NOT NULL,
    lease_token UUID        NOT NULL,
    started_at  TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    finished_at TIMESTAMPTZ,
    outcome     TEXT        NOT NULL DEFAULT 'running',
    error_code  TEXT,
    CONSTRAINT pk_outbox_attempts PRIMARY KEY (id),
    CONSTRAINT uq_outbox_attempts_event_no UNIQUE (event_id, attempt_no),
    CONSTRAINT ck_outbox_attempts_outcome
        CHECK (outcome IN ('running', 'succeeded', 'retry', 'dead', 'expired'))
);
CREATE INDEX idx_outbox_attempts_started ON system.outbox_attempts (started_at, id);

ALTER TABLE system.outbox_events OWNER TO db_owner;
ALTER TABLE system.outbox_attempts OWNER TO db_owner;
GRANT SELECT, INSERT, UPDATE ON system.outbox_events TO platform_executor;
GRANT SELECT, INSERT, UPDATE ON system.outbox_attempts TO platform_executor;
GRANT USAGE ON SEQUENCE system.outbox_events_id_seq, system.outbox_attempts_id_seq TO platform_executor;
REVOKE ALL ON system.outbox_events, system.outbox_attempts FROM PUBLIC;

-- Worker 校验邀请令牌时使用 db_owner 受控读取，不向普通租户 API 开放。
CREATE POLICY rls_invitations_bootstrap_select ON tenant.invitations
    FOR SELECT TO db_owner USING (true);
