import cookie from '@fastify/cookie';
import multipart from '@fastify/multipart';
import Fastify, { LogController } from 'fastify';
import { createPools, loadConfig } from './config/index.js';
import { registerDb } from './plugins/db.js';
import { registerErrors } from './plugins/errors.js';
import { registerRequestContext } from './plugins/request-context.js';
import { registerSecurity } from './plugins/security.js';
import { newRequestId } from './shared/tokens.js';
import { registerHealth } from './modules/health/routes.js';
import { registerAuthRoutes } from './modules/auth/routes.js';
import { createAuthService } from './modules/auth/service.js';
import { registerPlatformRoutes } from './modules/platform/routes.js';
import { registerTenantRoutes } from './modules/tenant/routes.js';
import { registerSystemRoutes } from './modules/system/routes.js';
import { registerPlatformRbacRoutes } from './modules/platform-rbac/routes.js';
import { registerAuditRoutes } from './modules/audit/routes.js';
import { registerProductRoutes } from './modules/product/routes.js';
import { registerBillingRoutes } from './modules/billing/routes.js';
import { createMailService } from './modules/mail/service.js';
import { registerMailRoutes } from './modules/mail/routes.js';
import { registerOutboxRoutes } from './modules/outbox/routes.js';
import { registerNotificationRoutes } from './modules/notifications/routes.js';
import { registerAnnouncementRoutes } from './modules/announcements/routes.js';
import { registerFileRoutes } from './modules/files/routes.js';
import { createFileService } from './modules/files/service.js';
import { registerIotRoutes } from './modules/iot/routes.js';
import { registerOverviewRoutes } from './modules/overview/routes.js';

export async function buildApp({ config, pools, logger } = {}) {
    const resolvedConfig = config ?? loadConfig();
    const resolvedPools = pools ?? createPools(resolvedConfig);

    const loggerOption =
        logger === undefined
            ? {
                  level: resolvedConfig.logLevel,
                  redact: {
                      paths: [
                          'req.headers.authorization',
                          'req.headers.cookie',
                          'password',
                          'access_token',
                          'refresh_token',
                          'token_digest',
                      ],
                      remove: true,
                  },
              }
            : logger;

    const app = Fastify({
        logger: loggerOption,
        genReqId: newRequestId,
        requestIdHeader: false,
        logController: new LogController({ disableRequestLogging: true }),
        bodyLimit: 1024 * 1024,
    });

    await app.register(cookie);
    await app.register(multipart, {
        defParamCharset: 'utf8',
        limits: {
            fileSize: resolvedConfig.files.maxBytes,
            files: 1,
            fields: 5,
        },
    });
    await registerSecurity(app, resolvedConfig);
    await registerDb(app, resolvedPools);
    await registerRequestContext(app);
    await registerErrors(app);

    await registerHealth(app);

    const authService = createAuthService(resolvedPools, resolvedConfig);
    const mailService = createMailService(resolvedPools, resolvedConfig);
    const fileService = createFileService(resolvedPools, resolvedConfig);
    await registerAuthRoutes(app, authService);
    await registerPlatformRoutes(app);
    await registerMailRoutes(app, mailService);
    await registerFileRoutes(app, fileService);
    await registerOutboxRoutes(app);
    await registerNotificationRoutes(app);
    await registerAnnouncementRoutes(app);
    await registerTenantRoutes(app, { mailService });
    await registerSystemRoutes(app);
    await registerPlatformRbacRoutes(app);
    await registerAuditRoutes(app);
    await registerProductRoutes(app);
    await registerBillingRoutes(app);
    await registerIotRoutes(app);
    await registerOverviewRoutes(app);

    return app;
}
