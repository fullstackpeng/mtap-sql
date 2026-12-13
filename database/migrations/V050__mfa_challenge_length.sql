-- V050：放宽 MFA 挑战长度。成熟 WebAuthn 库生成 48 字节挑战，仍保持最少 32 字节。
ALTER TABLE auth.mfa_challenges
    DROP CONSTRAINT ck_mfa_challenge_value;
ALTER TABLE auth.mfa_challenges
    ADD CONSTRAINT ck_mfa_challenge_value
    CHECK (octet_length(challenge) BETWEEN 32 AND 128);
