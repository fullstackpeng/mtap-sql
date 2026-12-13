import { envelopeSchema } from '../../shared/errors.js';

export const loginBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['username', 'password', 'audience'],
    properties: {
        username: { type: 'string', minLength: 1, maxLength: 100 },
        password: { type: 'string', minLength: 1, maxLength: 200 },
        audience: { type: 'string', enum: ['platform', 'tenant'] },
    },
};

export const mfaVerifyBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['mfa_ticket', 'response'],
    properties: {
        mfa_ticket: { type: 'string', minLength: 16, maxLength: 512 },
        response: { type: 'object' },
    },
};

export const mfaRegisterVerifyBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['mfa_ticket', 'response'],
    properties: {
        mfa_ticket: { type: 'string', minLength: 16, maxLength: 512 },
        response: { type: 'object' },
        label: { type: ['string', 'null'], maxLength: 100 },
    },
};

export const mfaCredentialParamsSchema = {
    type: 'object',
    additionalProperties: false,
    required: ['id'],
    properties: {
        id: { type: 'string', pattern: '^[0-9]{1,19}$' },
    },
};

export const tenantInvitationBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['token'],
    properties: {
        token: { type: 'string', minLength: 16, maxLength: 512 },
    },
};

export const onboardingCompleteBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['token', 'password'],
    properties: {
        token: { type: 'string', minLength: 16, maxLength: 512 },
        password: { type: 'string', minLength: 8, maxLength: 128 },
        display_name: { type: ['string', 'null'], maxLength: 100 },
    },
};

export const reauthBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['password'],
    properties: {
        password: { type: 'string', minLength: 1, maxLength: 200 },
    },
};

export const reauthVerifyBodySchema = {
    type: 'object',
    additionalProperties: false,
    required: ['mfa_ticket', 'response'],
    properties: {
        mfa_ticket: { type: 'string', minLength: 16, maxLength: 512 },
        response: { type: 'object' },
    },
};

export const authResponseSchema = {
    200: envelopeSchema,
    401: envelopeSchema,
    403: envelopeSchema,
    422: envelopeSchema,
    503: envelopeSchema,
};
