import { AppError, mapResult, ok } from '../../shared/errors.js';
import { extractBearer, tokenDigest } from '../../shared/tokens.js';
import { getMe } from './repository.js';
import { platformResponseSchema } from './schemas.js';

export async function registerPlatformRoutes(app) {
    app.get(
        '/api/platform/me',
        { schema: { response: platformResponseSchema } },
        async (request) => {
            const token = extractBearer(request);
            if (token === null) {
                throw new AppError(401, 'INVALID_TOKEN');
            }
            const result = mapResult(
                await getMe(app.pools.platform, tokenDigest(token), request.id),
            );
            return ok(result, request.id);
        },
    );
}
