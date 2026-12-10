const validationCodes = new Set(['FST_ERR_VALIDATION', 'VALIDATION_FAILED']);

export async function registerErrors(app) {
    app.setErrorHandler((error, request, reply) => {
        const statusCode =
            Number.isInteger(error.statusCode) && error.statusCode >= 400 && error.statusCode <= 599
                ? error.statusCode
                : 500;

        let code = error.code;
        if (validationCodes.has(code)) {
            code = 'VALIDATION_FAILED';
        } else if (!code) {
            code = statusCode >= 500 ? 'INTERNAL_ERROR' : 'REQUEST_FAILED';
        }

        request.log.error(
            { request_id: request.id, error_code: code, status_code: statusCode },
            'http.error',
        );

        reply.code(statusCode).send({
            code,
            data: null,
            request_id: request.id,
        });
    });
}
