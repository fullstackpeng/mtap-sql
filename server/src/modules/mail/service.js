import { randomUUID } from 'node:crypto';
import nodemailer from 'nodemailer';
import { AppError, mapResult } from '../../shared/errors.js';
import { tokenDigest } from '../../shared/tokens.js';
import { outboxRepository } from '../outbox/repository.js';
import { decryptMailSecret, encryptMailSecret } from './crypto.js';
import {
    allowMailSend,
    getMailSettings,
    getSendSettings,
    recordMailSend,
    recordMailTest,
    updateMailSettings,
} from './repository.js';
import {
    announcementTemplate,
    iotAlertTemplate,
    mailTestTemplate,
    tenantInvitationTemplate,
} from './templates.js';

function transportOptions(settings, secret) {
    return {
        host: settings.smtp_host,
        port: Number(settings.smtp_port),
        secure: Boolean(settings.smtp_secure),
        auth: {
            user: settings.smtp_user,
            pass: secret,
        },
        connectionTimeout: 10000,
        greetingTimeout: 10000,
        socketTimeout: 15000,
    };
}

function fromHeader(settings) {
    return {
        name: settings.from_name || 'mtap 平台',
        address: settings.from_address || settings.smtp_user,
    };
}

export function createMailService(pools, config) {
    async function loadSendConfiguration() {
        if (config.mail.disabled) {
            return { ok: false, reason: 'MAIL_SEND_DISABLED' };
        }
        const result = mapResult(await getSendSettings(pools.platform));
        if (!result.enabled) {
            return { ok: false, reason: 'MAIL_DISABLED' };
        }
        if (!result.smtp_user || !result.from_address) {
            return { ok: false, reason: 'MAIL_NOT_CONFIGURED' };
        }
        if (!result.smtp_secret_ciphertext) {
            return { ok: false, reason: 'MAIL_SECRET_NOT_CONFIGURED' };
        }
        const secret = decryptMailSecret(
            Buffer.from(result.smtp_secret_ciphertext, 'hex'),
            config.mail.settingsKey,
        );
        return {
            ok: true,
            settings: result,
            secret,
            appUrl: result.tenant_app_url || config.origins.tenant,
        };
    }

    async function deliver(to, subject, text, html) {
        let configuration;
        try {
            configuration = await loadSendConfiguration();
        } catch (error) {
            if (error instanceof AppError) {
                return { sent: false, reason: error.code };
            }
            return { sent: false, reason: 'MAIL_CONFIGURATION_ERROR' };
        }
        if (!configuration.ok) {
            return { sent: false, reason: configuration.reason };
        }

        const transport = nodemailer.createTransport(
            transportOptions(configuration.settings, configuration.secret),
        );
        try {
            await transport.sendMail({
                from: fromHeader(configuration.settings),
                to,
                replyTo: configuration.settings.reply_to || undefined,
                subject,
                text,
                html,
            });
            return { sent: true };
        } catch (error) {
            return {
                sent: false,
                reason: 'MAIL_SEND_FAILED',
                detail: typeof error?.code === 'string' ? error.code : null,
            };
        } finally {
            transport.close();
        }
    }

    async function getSettings(accessTokenHash, requestId) {
        return mapResult(await getMailSettings(pools.platform, accessTokenHash, requestId));
    }

    async function updateSettings(accessTokenHash, requestId, body) {
        const secretCiphertext =
            body.smtp_secret && body.smtp_secret.length > 0
                ? encryptMailSecret(body.smtp_secret, config.mail.settingsKey)
                : null;
        return mapResult(
            await updateMailSettings(
                pools.platform,
                accessTokenHash,
                requestId,
                body,
                secretCiphertext,
            ),
        );
    }

    async function sendTest(accessTokenHash, requestId, recipient) {
        const template = mailTestTemplate();
        const result = await deliver(recipient, template.title, template.text, template.html);
        mapResult(
            await recordMailTest(
                pools.platform,
                accessTokenHash,
                requestId,
                result.sent ? 'success' : 'failure',
                result.sent ? null : result.reason,
            ),
        );
        return result;
    }

    async function isReady() {
        try {
            const configuration = await loadSendConfiguration();
            return { ready: configuration.ok, reason: configuration.reason ?? null };
        } catch (error) {
            return {
                ready: false,
                reason: error instanceof AppError ? error.code : 'MAIL_CONFIGURATION_ERROR',
            };
        }
    }

    async function queueTenantInvitation({
        to,
        tenantId,
        invitationId,
        tenantName,
        inviterName,
        token,
        expiresAt,
        accountPending,
    }) {
        if (!to) {
            return { queued: false, reason: 'NO_TARGET_EMAIL' };
        }
        const readiness = await isReady();
        if (!readiness.ready) {
            return { queued: false, reason: readiness.reason };
        }

        let tokenCiphertext;
        try {
            tokenCiphertext = encryptMailSecret(token, config.mail.settingsKey);
        } catch (error) {
            return {
                queued: false,
                reason: error instanceof AppError ? error.code : 'MAIL_KEY_UNAVAILABLE',
            };
        }

        const tokenHash = tokenDigest(token);
        const eventId = randomUUID();
        const result = mapResult(
            await outboxRepository.enqueue(pools.platform, {
                eventId,
                eventType: 'email.tenant_invitation',
                dedupeKey: `tenant-invitation:${invitationId}:${tokenHash.toString('hex').slice(0, 16)}`,
                payload: {
                    tenant_id: tenantId,
                    invitation_id: invitationId,
                    recipient: to,
                    tenant_name: tenantName,
                    inviter_name: inviterName,
                    token_ciphertext: tokenCiphertext.toString('hex'),
                    token_hash: tokenHash.toString('hex'),
                    expires_at: expiresAt,
                    account_pending: accountPending === true,
                },
                maxAttempts: 8,
            }),
        );
        return { queued: true, event_id: result.event_id };
    }

    async function sendTenantInvitation({
        to,
        tenantId,
        invitationId,
        tenantName,
        inviterName,
        token,
        expiresAt,
        accountPending,
    }) {
        if (!to) {
            return { sent: false, reason: 'NO_TARGET_EMAIL' };
        }

        let configuration;
        try {
            configuration = await loadSendConfiguration();
        } catch (error) {
            await recordMailSend(pools.platform, {
                tenantId,
                invitationId,
                recipient: to,
                templateCode: 'tenant.invitation',
                status: 'skipped',
                errorCode: error instanceof AppError ? error.code : 'MAIL_CONFIGURATION_ERROR',
            });
            if (error instanceof AppError) {
                return { sent: false, reason: error.code };
            }
            return { sent: false, reason: 'MAIL_CONFIGURATION_ERROR' };
        }
        if (!configuration.ok) {
            await recordMailSend(pools.platform, {
                tenantId,
                invitationId,
                recipient: to,
                templateCode: 'tenant.invitation',
                status: 'skipped',
                errorCode: configuration.reason,
            });
            return { sent: false, reason: configuration.reason };
        }

        const allowed = mapResult(await allowMailSend(pools.platform, tenantId, to));
        if (!allowed.ok) {
            await recordMailSend(pools.platform, {
                tenantId,
                invitationId,
                recipient: to,
                templateCode: 'tenant.invitation',
                status: 'skipped',
                errorCode: allowed.reason,
            });
            return { sent: false, reason: allowed.reason };
        }

        const path = accountPending ? '/onboarding?token=' : '/login?invite=';
        const link = `${configuration.appUrl.replace(/\/$/, '')}${path}${encodeURIComponent(token)}`;
        const template = tenantInvitationTemplate({
            tenantName,
            inviterName,
            link,
            expiresAt,
            accountPending,
        });

        const transport = nodemailer.createTransport(
            transportOptions(configuration.settings, configuration.secret),
        );
        try {
            await transport.sendMail({
                from: fromHeader(configuration.settings),
                to,
                replyTo: configuration.settings.reply_to || undefined,
                subject: template.title,
                text: template.text,
                html: template.html,
            });
            await recordMailSend(pools.platform, {
                tenantId,
                invitationId,
                recipient: to,
                templateCode: 'tenant.invitation',
                status: 'sent',
            });
            return { sent: true };
        } catch (error) {
            await recordMailSend(pools.platform, {
                tenantId,
                invitationId,
                recipient: to,
                templateCode: 'tenant.invitation',
                status: 'failed',
                errorCode: typeof error?.code === 'string' ? error.code : 'MAIL_SEND_FAILED',
            });
            return {
                sent: false,
                reason: 'MAIL_SEND_FAILED',
                detail: typeof error?.code === 'string' ? error.code : null,
            };
        } finally {
            transport.close();
        }
    }

    async function sendAnnouncementEmail({ to, tenantId, title, body, link, tenantName }) {
        if (!to) {
            return { sent: false, reason: 'NO_TARGET_EMAIL' };
        }
        const configuration = await loadSendConfiguration();
        if (!configuration.ok) {
            await recordMailSend(pools.platform, {
                tenantId,
                recipient: to,
                templateCode: 'announcement',
                status: 'skipped',
                errorCode: configuration.reason,
            });
            return { sent: false, reason: configuration.reason };
        }
        const allowed = mapResult(await allowMailSend(pools.platform, tenantId, to));
        if (!allowed.ok) {
            await recordMailSend(pools.platform, {
                tenantId,
                recipient: to,
                templateCode: 'announcement',
                status: 'skipped',
                errorCode: allowed.reason,
            });
            return { sent: false, reason: allowed.reason };
        }

        const template = announcementTemplate({ title, body, link, tenantName });
        const transport = nodemailer.createTransport(
            transportOptions(configuration.settings, configuration.secret),
        );
        try {
            await transport.sendMail({
                from: fromHeader(configuration.settings),
                to,
                replyTo: configuration.settings.reply_to || undefined,
                subject: template.title,
                text: template.text,
                html: template.html,
            });
            await recordMailSend(pools.platform, {
                tenantId,
                recipient: to,
                templateCode: 'announcement',
                status: 'sent',
            });
            return { sent: true };
        } catch (error) {
            await recordMailSend(pools.platform, {
                tenantId,
                recipient: to,
                templateCode: 'announcement',
                status: 'failed',
                errorCode: typeof error?.code === 'string' ? error.code : 'MAIL_SEND_FAILED',
            });
            return {
                sent: false,
                reason: 'MAIL_SEND_FAILED',
                detail: typeof error?.code === 'string' ? error.code : null,
            };
        } finally {
            transport.close();
        }
    }

    async function sendIotAlert({ to, tenantId, alertId, title, body, link, event }) {
        if (!to) {
            return { sent: false, reason: 'NO_TARGET_EMAIL' };
        }
        const configuration = await loadSendConfiguration();
        if (!configuration.ok) {
            await recordMailSend(pools.platform, {
                tenantId,
                recipient: to,
                templateCode: 'iot.alert',
                status: 'skipped',
                errorCode: configuration.reason,
            });
            return { sent: false, reason: configuration.reason };
        }
        const allowed = mapResult(await allowMailSend(pools.platform, tenantId, to));
        if (!allowed.ok) {
            await recordMailSend(pools.platform, {
                tenantId,
                recipient: to,
                templateCode: 'iot.alert',
                status: 'skipped',
                errorCode: allowed.reason,
            });
            return { sent: false, reason: allowed.reason };
        }

        const template = iotAlertTemplate({ title, body, link, event });
        const transport = nodemailer.createTransport(
            transportOptions(configuration.settings, configuration.secret),
        );
        try {
            await transport.sendMail({
                from: fromHeader(configuration.settings),
                to,
                replyTo: configuration.settings.reply_to || undefined,
                subject: template.title,
                text: template.text,
                html: template.html,
            });
            await recordMailSend(pools.platform, {
                tenantId,
                recipient: to,
                templateCode: 'iot.alert',
                status: 'sent',
            });
            return { sent: true };
        } catch (error) {
            await recordMailSend(pools.platform, {
                tenantId,
                recipient: to,
                templateCode: 'iot.alert',
                status: 'failed',
                errorCode: typeof error?.code === 'string' ? error.code : 'MAIL_SEND_FAILED',
            });
            return {
                sent: false,
                reason: 'MAIL_SEND_FAILED',
                detail: typeof error?.code === 'string' ? error.code : null,
            };
        } finally {
            transport.close();
        }
    }

    return {
        getSettings,
        updateSettings,
        sendTest,
        sendTenantInvitation,
        queueTenantInvitation,
        sendAnnouncementEmail,
        sendIotAlert,
        isReady,
    };
}
