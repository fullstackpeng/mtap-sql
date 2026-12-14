import dotenv from 'dotenv';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import pg from 'pg';

const configDir = path.dirname(fileURLToPath(import.meta.url));
dotenv.config({ path: path.resolve(configDir, '../../../.env'), quiet: true });
dotenv.config({ path: path.resolve(configDir, '../../.env'), override: true, quiet: true });

const { Pool } = pg;

const defaultDatabaseUrl = {
    auth: 'postgres://auth_api@127.0.0.1:5432/mtap-sql',
    platform: 'postgres://platform_api@127.0.0.1:5432/mtap-sql',
    tenant: 'postgres://tenant_api@127.0.0.1:5432/mtap-sql',
    worker: 'postgres://worker_api@127.0.0.1:5432/mtap-sql',
};

export function loadConfig(env = process.env) {
    const nodeEnv = env.NODE_ENV ?? 'development';
    const origins = {
        platform: env.PLATFORM_ORIGIN ?? 'http://127.0.0.1:5173',
        tenant: env.TENANT_ORIGIN ?? 'http://127.0.0.1:5174',
    };
    return {
        port: Number.parseInt(env.PORT ?? '3000', 10),
        logLevel: env.LOG_LEVEL ?? 'info',
        nodeEnv,
        cookieSecure: nodeEnv === 'production',
        origins,
        mail: {
            settingsKey: env.MAIL_SETTINGS_KEY ?? null,
            disabled: env.MAIL_SEND_DISABLED === 'true',
        },
        files: {
            // 文件存储密钥优先使用独立密钥，未配置时复用邮件设置密钥。
            settingsKey: env.FILE_SETTINGS_KEY ?? env.MAIL_SETTINGS_KEY ?? null,
            maxBytes: Number.parseInt(env.FILE_MAX_BYTES ?? '20971520', 10),
            exportRetentionDays: Number.parseInt(env.EXPORT_RETENTION_DAYS ?? '7', 10),
        },
        webauthn: {
            rpID: env.WEBAUTHN_RP_ID ?? new URL(origins.platform).hostname,
            rpName: env.WEBAUTHN_RP_NAME ?? 'mtap-sql',
            // 平台强制 MFA 需在完成首批安全密钥注册后由部署配置显式开启，避免初始化锁死。
            platformRequired: (env.AUTH_MFA_PLATFORM_REQUIRED ?? 'false') === 'true',
        },
        database: {
            auth: env.DATABASE_AUTH_URL ?? defaultDatabaseUrl.auth,
            platform: env.DATABASE_PLATFORM_URL ?? defaultDatabaseUrl.platform,
            tenant: env.DATABASE_TENANT_URL ?? defaultDatabaseUrl.tenant,
            worker: env.DATABASE_WORKER_URL ?? defaultDatabaseUrl.worker,
        },
    };
}

export function createPools(config) {
    const build = (connectionString, applicationName) =>
        new Pool({
            connectionString,
            max: 10,
            connectionTimeoutMillis: 3000,
            idleTimeoutMillis: 30000,
            application_name: applicationName,
            options: '-c statement_timeout=10000',
        });

    return {
        auth: build(config.database.auth, 'saas-auth'),
        platform: build(config.database.platform, 'saas-platform'),
        tenant: build(config.database.tenant, 'saas-tenant'),
        worker: build(config.database.worker, 'saas-worker'),
    };
}
