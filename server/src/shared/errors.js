export class AppError extends Error {
    constructor(statusCode, code, message) {
        super(message ?? code);
        this.statusCode = statusCode;
        this.code = code;
    }
}

const errorStatus = {
    INVALID_CREDENTIALS: 401,
    INVALID_TOKEN: 401,
    SESSION_INVALID: 401,
    INVALID_REFRESH_TOKEN: 401,
    REFRESH_REUSE: 401,
    REFRESH_EXPIRED: 401,
    AUDIENCE_MISMATCH: 403,
    NOT_PLATFORM_MEMBER: 403,
    NOT_ACTIVE_MEMBER: 403,
    PERMISSION_DENIED: 403,
    TENANT_NOT_FOUND: 404,
    STALE_CREDENTIAL: 409,
    STATE_CONFLICT: 409,
    VERSION_CONFLICT: 409,
    PRECONDITION_FAILED: 422,
    CODE_CONFLICT: 409,
    CODE_GENERATION_FAILED: 409,
    ITEM_NOT_FOUND: 404,
    INVITATION_UNAVAILABLE: 409,
    MEMBER_NOT_FOUND: 404,
    INVITATION_NOT_FOUND: 404,
    LAST_OWNER_PROTECTED: 409,
    IDENTITY_CONFLICT: 409,
    ROLE_NOT_FOUND: 404,
    BUILTIN_ROLE_PROTECTED: 409,
    ROLE_IN_USE: 409,
    PERMISSION_ESCALATION: 403,
    SELF_ROLE_CHANGE: 403,
    OWNER_MANAGE_REQUIRED: 403,
    INVALID_ARGUMENT: 422,
    INVALID_AUDIENCE: 422,
};

export function mapResult(result) {
    if (result?.ok === true) {
        return result;
    }
    const code = result?.error ?? 'INTERNAL_ERROR';
    const statusCode = errorStatus[code] ?? (code === 'INTERNAL_ERROR' ? 500 : 422);
    throw new AppError(statusCode, code);
}

export function ok(data, requestId) {
    return { code: 'OK', data, request_id: requestId };
}

export const envelopeSchema = {
    type: 'object',
    additionalProperties: false,
    required: ['code', 'data', 'request_id'],
    properties: {
        code: { type: 'string' },
        data: {},
        request_id: { type: 'string' },
    },
};
