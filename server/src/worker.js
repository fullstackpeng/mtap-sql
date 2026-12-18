import { createPools, loadConfig } from './config/index.js';
import { createMailService } from './modules/mail/service.js';
import { decryptMailSecret } from './modules/mail/crypto.js';
import { outboxRepository } from './modules/outbox/repository.js';
import {
    failAnnouncementExportJob,
    processAnnouncementExportJob,
} from './modules/exports/worker.js';
import { cleanupExportJobs } from './modules/exports/cleanup.js';

const config = loadConfig();
const pools = createPools(config);
const mailService = createMailService({ ...pools, platform: pools.worker }, config);
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

let running = true;
let lastCleanupAt = 0;

async function complete(event, outcome, errorCode) {
    const result = await outboxRepository.complete(
        pools.worker,
        event.event_id,
        event.lease_token,
        outcome,
        errorCode,
    );
    if (!result.ok) {
        console.warn(`[worker] complete failed for ${event.event_id}: ${result.error}`);
    }
}

async function processEvent(event) {
    if (event.event_type === 'announcement.export') {
        const payload = event.payload ?? {};
        const jobId = Number(payload.job_id);
        try {
            const result = await processAnnouncementExportJob(pools, config, jobId);
            console.log(`[worker] export job ${jobId} ready: ${result.file_name}`);
            await complete(event, 'succeeded', null);
        } catch (error) {
            const code = error?.code ?? 'EXPORT_FAILED';
            await failAnnouncementExportJob(pools, jobId, code);
            await complete(event, 'retry', code);
        }
        return;
    }

    if (event.event_type === 'email.announcement') {
        const payload = event.payload ?? {};
        try {
            const validation = await outboxRepository.validateAnnouncementEmail(
                pools.worker,
                payload.announcement_id ? Number(payload.announcement_id) : null,
                payload.tenant_announcement_id ? Number(payload.tenant_announcement_id) : null,
                payload.tenant_id ? Number(payload.tenant_id) : null,
            );
            if (!validation.ok) {
                await complete(event, 'dead', validation.error ?? 'ANNOUNCEMENT_NOT_FOUND');
                return;
            }
            const tenantId = payload.tenant_id ? Number(payload.tenant_id) : null;
            const link = tenantId
                ? `${config.origins.tenant.replace(/\/$/, '')}/announcements`
                : `${config.origins.platform.replace(/\/$/, '')}/announcements`;
            const result = await mailService.sendAnnouncementEmail({
                to: payload.recipient,
                tenantId,
                title: validation.title,
                body: validation.body,
                link,
                tenantName: null,
            });
            if (result.sent) {
                await complete(event, 'succeeded', null);
            } else if (result.reason === 'NO_TARGET_EMAIL') {
                await complete(event, 'dead', result.reason);
            } else {
                await complete(event, 'retry', result.reason ?? 'MAIL_SEND_FAILED');
            }
        } catch (error) {
            await complete(event, 'retry', error?.code ?? 'WORKER_EXCEPTION');
        }
        return;
    }

    if (event.event_type === 'email.iot_alert') {
        const payload = event.payload ?? {};
        try {
            if (!payload.recipient || !payload.title) {
                await complete(event, 'dead', 'INVALID_PAYLOAD');
                return;
            }
            const tenantId = payload.tenant_id ? Number(payload.tenant_id) : null;
            const link = `${config.origins.tenant.replace(/\/$/, '')}/iot/alerts${
                payload.alert_id ? `?alert_id=${encodeURIComponent(payload.alert_id)}` : ''
            }`;
            const result = await mailService.sendIotAlert({
                to: payload.recipient,
                tenantId,
                alertId: payload.alert_id,
                title: payload.title,
                body: payload.body ?? '',
                link,
                event: payload.event ?? 'triggered',
            });
            if (result.sent) {
                await complete(event, 'succeeded', null);
            } else if (result.reason === 'NO_TARGET_EMAIL') {
                await complete(event, 'dead', result.reason);
            } else {
                await complete(event, 'retry', result.reason ?? 'MAIL_SEND_FAILED');
            }
        } catch (error) {
            await complete(event, 'retry', error?.code ?? 'WORKER_EXCEPTION');
        }
        return;
    }

    if (event.event_type !== 'email.tenant_invitation') {
        await complete(event, 'dead', 'UNKNOWN_EVENT_TYPE');
        return;
    }

    const payload = event.payload ?? {};
    try {
        const tokenHash = Buffer.from(payload.token_hash, 'hex');
        const validation = await outboxRepository.validateInvitationToken(
            pools.worker,
            Number(payload.invitation_id),
            tokenHash,
        );
        if (!validation.ok) {
            await complete(event, 'dead', validation.error ?? 'INVITATION_TOKEN_STALE');
            return;
        }

        const token = decryptMailSecret(
            Buffer.from(payload.token_ciphertext, 'hex'),
            config.mail.settingsKey,
        );
        const result = await mailService.sendTenantInvitation({
            to: payload.recipient,
            tenantId: Number(payload.tenant_id),
            invitationId: Number(payload.invitation_id),
            tenantName: payload.tenant_name,
            inviterName: payload.inviter_name,
            token,
            expiresAt: payload.expires_at,
            accountPending: payload.account_pending === true,
        });

        if (result.sent) {
            await complete(event, 'succeeded', null);
            return;
        }

        if (result.reason === 'NO_TARGET_EMAIL') {
            await complete(event, 'dead', result.reason);
            return;
        }

        console.warn(
            `[worker] email ${payload.invitation_id} not sent: ${result.reason ?? 'UNKNOWN'}`,
        );
        await complete(event, 'retry', result.reason ?? 'MAIL_SEND_FAILED');
    } catch (error) {
        await complete(event, 'retry', error?.code ?? 'WORKER_EXCEPTION');
    }
}

async function cleanupAnnouncements() {
    try {
        const { rows } = await pools.worker.query(
            'SELECT system.cleanup_announcements(500, 365) AS result',
        );
        const result = rows[0]?.result;
        if (result?.ok) {
            console.log(
                `[worker] announcement cleanup platform=${result.platform_deleted} tenant=${result.tenant_deleted}`,
            );
        }
    } catch (error) {
        console.error('[worker] announcement cleanup failed', error?.message ?? error);
    }
}

async function loop() {
    while (running) {
        let processed = 0;
        try {
            if (Date.now() - lastCleanupAt > 24 * 60 * 60 * 1000) {
                lastCleanupAt = Date.now();
                await cleanupAnnouncements();
                await cleanupExportJobs(pools, config);
            }
            await outboxRepository.recover(pools.worker, 50);
            const claimedInvites = await outboxRepository.claimForType(
                pools.worker,
                10,
                120,
                'email.tenant_invitation',
            );
            const claimedAnnouncements = await outboxRepository.claimForType(
                pools.worker,
                10,
                120,
                'email.announcement',
            );
            const claimedExports = await outboxRepository.claimForType(
                pools.worker,
                10,
                120,
                'announcement.export',
            );
            const claimedAlertEmails = await outboxRepository.claimForType(
                pools.worker,
                10,
                120,
                'email.iot_alert',
            );
            const events = [
                ...(claimedInvites.events ?? []),
                ...(claimedAnnouncements.events ?? []),
                ...(claimedExports.events ?? []),
                ...(claimedAlertEmails.events ?? []),
            ];
            processed = events.length;
            for (const event of events) {
                if (!running) break;
                await processEvent(event);
            }
        } catch (error) {
            console.error('[worker] loop error', error?.message ?? error);
        }
        await sleep(processed > 0 ? 1000 : 5000);
    }
}

async function shutdown() {
    running = false;
    await Promise.allSettled([pools.worker.end(), pools.platform.end()]);
    process.exit(0);
}

process.on('SIGTERM', shutdown);
process.on('SIGINT', shutdown);

console.log('[worker] outbox worker started');
loop();
