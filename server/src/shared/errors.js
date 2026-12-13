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
    CSRF_INVALID: 403,
    MFA_REQUIRED: 401,
    MFA_ENROLLMENT_REQUIRED: 403,
    INVALID_MFA: 401,
    INVALID_CHALLENGE: 401,
    CHALLENGE_EXPIRED: 401,
    MFA_NOT_ENROLLED: 409,
    MFA_MIN_CREDENTIALS: 409,
    CREDENTIAL_NOT_FOUND: 404,
    CREDENTIAL_CONFLICT: 409,
    NOT_PLATFORM_MEMBER: 403,
    NOT_ACTIVE_MEMBER: 403,
    PERMISSION_DENIED: 403,
    TENANT_NOT_FOUND: 404,
    DEPARTMENT_NOT_FOUND: 404,
    DEPARTMENT_IN_USE: 409,
    POSITION_NOT_FOUND: 404,
    POSITION_IN_USE: 409,
    STALE_CREDENTIAL: 409,
    STATE_CONFLICT: 409,
    VERSION_CONFLICT: 409,
    PRECONDITION_FAILED: 422,
    CODE_CONFLICT: 409,
    CODE_GENERATION_FAILED: 409,
    ITEM_NOT_FOUND: 404,
    TARGET_NOT_FOUND: 404,
    TARGET_INACTIVE: 409,
    ALREADY_MEMBER: 409,
    MEMBER_SUSPENDED: 409,
    TRANSFER_NOT_FOUND: 404,
    TRANSFER_UNAVAILABLE: 409,
    TRANSFER_EXPIRED: 409,
    ONBOARDING_REQUIRED: 409,
    ONBOARDING_REQUIRES_USERNAME: 422,
    ONBOARDING_UNAVAILABLE: 409,
    INVITATION_UNAVAILABLE: 409,
    MEMBER_NOT_FOUND: 404,
    INVITATION_NOT_FOUND: 404,
    LAST_OWNER_PROTECTED: 409,
    IDENTITY_CONFLICT: 409,
    ROLE_NOT_FOUND: 404,
    BUILTIN_ROLE_PROTECTED: 409,
    ROLE_IN_USE: 409,
    OWNER_PROTECTED: 403,
    PERMISSION_ESCALATION: 403,
    SELF_ROLE_CHANGE: 403,
    OWNER_MANAGE_REQUIRED: 403,
    PRODUCT_NOT_FOUND: 404,
    FEATURE_NOT_FOUND: 404,
    QUOTA_NOT_FOUND: 404,
    PLAN_NOT_FOUND: 404,
    PLAN_VERSION_NOT_FOUND: 404,
    SUBSCRIPTION_NOT_FOUND: 404,
    PERIOD_NOT_FOUND: 404,
    VERSION_IMMUTABLE: 409,
    TRIAL_ALREADY_USED: 409,
    PERIOD_OVERLAP: 409,
    FUTURE_PERIOD_EXISTS: 409,
    OVERRIDE_OVERLAP: 409,
    NO_ACTIVE_PERIOD: 409,
    QUOTA_EXCEEDED: 409,
    IDEMPOTENCY_CONFLICT: 409,
    IDEMPOTENCY_IN_PROGRESS: 409,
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
