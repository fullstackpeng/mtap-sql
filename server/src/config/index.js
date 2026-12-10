import pg from 'pg';

const { Pool } = pg;

const defaultDatabaseUrl = {
    auth: 'postgres://auth_api@127.0.0.1:5432/mtap-sql',
    platform: 'postgres://platform_api@127.0.0.1:5432/mtap-sql',
    tenant: 'postgres://tenant_api@127.0.0.1:5432/mtap-sql',
};

export function loadConfig(env = process.env) {
    return {
        port: Number.parseInt(env.PORT ?? '3000', 10),
        logLevel: env.LOG_LEVEL ?? 'info',
        nodeEnv: env.NODE_ENV ?? 'development',
        cookieSecure: (env.NODE_ENV ?? 'development') === 'production',
        origins: {
            platform: env.PLATFORM_ORIGIN ?? 'http://127.0.0.1:5173',
            tenant: env.TENANT_ORIGIN ?? 'http://127.0.0.1:5174',
        },
        database: {
            auth: env.DATABASE_AUTH_URL ?? defaultDatabaseUrl.auth,
            platform: env.DATABASE_PLATFORM_URL ?? defaultDatabaseUrl.platform,
            tenant: env.DATABASE_TENANT_URL ?? defaultDatabaseUrl.tenant,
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
    };
}
