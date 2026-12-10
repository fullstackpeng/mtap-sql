// 本地开发迁移执行器：保持 Flyway 兼容的文件命名与版本语义。
// 唯一目标数据库由 DATABASE_MIGRATOR_URL 指定，默认指向 mtap-sql。
// 生产环境仍应使用 Flyway CLI 执行 database/migrations 与 database/repeatable。

import { createHash } from 'node:crypto';
import { readFile, readdir } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import pg from 'pg';

const { Client } = pg;
const here = path.dirname(fileURLToPath(import.meta.url));
const databaseDir = path.resolve(here, '..');
const connectionString =
    process.env.DATABASE_MIGRATOR_URL || 'postgres://postgres@127.0.0.1:5432/mtap-sql';

const sha256 = (text) => createHash('sha256').update(text).digest('hex');

async function listSqlFiles(directory) {
    const entries = await readdir(directory);
    return entries.filter((name) => name.endsWith('.sql')).sort();
}

async function main() {
    const client = new Client({ connectionString });
    await client.connect();

    try {
        await client.query('CREATE SCHEMA IF NOT EXISTS mtap_meta');
        await client.query(`
            CREATE TABLE IF NOT EXISTS mtap_meta.dev_migrations (
                version TEXT PRIMARY KEY,
                filename TEXT NOT NULL,
                checksum TEXT NOT NULL,
                applied_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp()
            )
        `);

        const historyRows = await client.query('SELECT version, checksum FROM mtap_meta.dev_migrations');
        const history = new Map(historyRows.rows.map((row) => [row.version, row.checksum]));

        async function apply(file, absolutePath, version) {
            const sql = await readFile(absolutePath, 'utf8');
            const checksum = sha256(sql);
            if (history.get(version) === checksum) {
                console.log(`SKIP  ${version}  ${file}`);
                return;
            }
            await client.query('BEGIN');
            try {
                await client.query(sql);
                await client.query(
                    `INSERT INTO mtap_meta.dev_migrations (version, filename, checksum)
                     VALUES ($1, $2, $3)
                     ON CONFLICT (version) DO UPDATE
                     SET filename = EXCLUDED.filename,
                         checksum = EXCLUDED.checksum,
                         applied_at = clock_timestamp()`,
                    [version, file, checksum],
                );
                await client.query('COMMIT');
                history.set(version, checksum);
                console.log(`APPLY ${version}  ${file}`);
            } catch (error) {
                await client.query('ROLLBACK');
                throw new Error(`${file} 执行失败: ${error.message}`);
            }
        }

        await apply(
            'roles.sql',
            path.join(databaseDir, 'bootstrap', 'roles.sql'),
            'bootstrap',
        );

        for (const file of await listSqlFiles(path.join(databaseDir, 'migrations'))) {
            await apply(file, path.join(databaseDir, 'migrations', file), `V:${file}`);
        }

        for (const file of await listSqlFiles(path.join(databaseDir, 'repeatable'))) {
            await apply(file, path.join(databaseDir, 'repeatable', file), `R:${file}`);
        }

        console.log('迁移完成；目标数据库由 DATABASE_MIGRATOR_URL 指定。');
    } finally {
        await client.end();
    }
}

main().catch((error) => {
    console.error(error);
    process.exitCode = 1;
});
