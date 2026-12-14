import { createHash } from 'node:crypto';
import { mapResult } from '../../shared/errors.js';
import { buildObjectKey, createObjectStore } from '../files/object-store.js';
import { exportRepository } from './repository.js';

function csvCell(value) {
    let text = String(value ?? '');
    if (/^[=+\-@]/.test(text)) text = `'${text}`;
    return `"${text.replaceAll('"', '""')}"`;
}

function toCsv(headers, rows) {
    const lines = [headers, ...rows].map((row) => row.map(csvCell).join(','));
    return `\uFEFF${lines.join('\r\n')}\r\n`;
}

function timestamp() {
    return new Date().toISOString().replace(/[-:]/g, '').replace(/\..+/, '').replace('T', '-');
}

export async function processAnnouncementExportJob(pools, config, jobId) {
    const job = mapResult(await exportRepository.getJob(pools.worker, jobId));
    if (job.status === 'ready') {
        return { ok: true, file_id: job.file_id, file_name: job.file_name };
    }

    mapResult(await exportRepository.start(pools.worker, jobId));

    let rows;
    let headers;
    if (job.context_type === 'platform') {
        rows = (await exportRepository.platformReads(
            pools.worker,
            Number(job.resource_id),
        )) ?? [];
        headers = ['上下文', '租户编码', '租户名称', '用户 ID', '用户名', '显示名称', '阅读时间'];
        rows = rows.map((row) => [
            row.context_type === 'platform' ? '平台' : '租户',
            row.tenant_code ?? '',
            row.tenant_name ?? '',
            row.user_id ?? '',
            row.username ?? '',
            row.display_name ?? '',
            row.read_at ?? '',
        ]);
    } else {
        rows = (await exportRepository.tenantReads(
            pools.worker,
            Number(job.tenant_id),
            Number(job.resource_id),
        )) ?? [];
        headers = ['成员 ID', '用户名', '显示名称', '阅读时间'];
        rows = rows.map((row) => [
            row.member_id ?? '',
            row.username ?? '',
            row.display_name ?? '',
            row.read_at ?? '',
        ]);
    }

    const buffer = Buffer.from(toCsv(headers, rows), 'utf8');
    const name = `announcement-reads-${job.resource_id}-${timestamp()}.csv`;
    const store = createObjectStore(pools, config);
    const storage = await store.resolveStorage(null);
    const scope =
        job.context_type === 'platform'
            ? 'exports/platform/announcements'
            : `exports/tenants/${job.tenant_id}/announcements`;
    const objectKey = buildObjectKey(scope, name);

    await store.putObject(storage, objectKey, buffer, 'text/csv');
    try {
        const finished = mapResult(
            await exportRepository.finish(pools.worker, jobId, {
                storageId: Number(storage.id),
                objectKey,
                name,
                contentType: 'text/csv',
                size: buffer.length,
                sha256: createHash('sha256').update(buffer).digest(),
            }),
        );
        await exportRepository
            .notifyReady(
                pools.worker,
                jobId,
                config.files?.exportRetentionDays ?? 7,
            )
            .catch(() => {});
        return finished;
    } catch (error) {
        await store.deleteObject(storage, objectKey).catch(() => {});
        throw error;
    }
}

export async function failAnnouncementExportJob(pools, jobId, errorCode) {
    await exportRepository.fail(pools.worker, jobId, errorCode).catch(() => {});
}
