import { createObjectStore } from '../files/object-store.js';
import { exportRepository } from './repository.js';

export async function cleanupExportJobs(pools, config) {
    const configured = Number(config.files?.exportRetentionDays ?? 7);
    const retentionDays =
        Number.isInteger(configured) && configured >= 1 && configured <= 365 ? configured : 7;
    let jobs;
    try {
        jobs = await exportRepository.listExpired(pools.worker, retentionDays, 100);
    } catch (error) {
        console.error('[worker] export cleanup list failed', error?.message ?? error);
        return 0;
    }
    if (!Array.isArray(jobs) || jobs.length === 0) return 0;

    const store = createObjectStore(pools, config);
    let cleaned = 0;
    for (const job of jobs) {
        try {
            if (job.storage_id && job.object_key) {
                const storage = await store.resolveStorage(Number(job.storage_id));
                await store.deleteObject(storage, job.object_key);
            }
            await exportRepository.completeCleanup(pools.worker, Number(job.job_id));
            cleaned += 1;
        } catch (error) {
            console.error(
                `[worker] export cleanup failed for job ${job.job_id}:`,
                error?.message ?? error,
            );
        }
    }
    if (cleaned > 0) {
        console.log(`[worker] export cleanup removed=${cleaned} retentionDays=${retentionDays}`);
    }
    return cleaned;
}
