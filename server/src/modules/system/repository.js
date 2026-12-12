export async function listDictionaries(pool, accessTokenHash, requestId, includeDisabled, params = {}) {
    const { rows } = await pool.query(
        `SELECT api_platform.list_dictionaries(
            $1::bytea, $2::uuid, $3::boolean, $4::integer, $5::integer
         ) AS result`,
        [accessTokenHash, requestId, includeDisabled, params.limit ?? 20, params.offset ?? 0],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function dictionaryItems(pool, accessTokenHash, requestId, code) {
    const { rows } = await pool.query(
        'SELECT api_platform.dictionary_items($1::bytea, $2::uuid, $3::text) AS result',
        [accessTokenHash, requestId, code],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function createDictionaryItem(pool, accessTokenHash, requestId, code, body) {
    const { rows } = await pool.query(
        `SELECT api_platform.create_dictionary_item(
            $1::bytea, $2::uuid, $3::text, $4::text, $5::text, $6::text, $7::integer
         ) AS result`,
        [accessTokenHash, requestId, code, body.code, body.label, body.description ?? null, body.sort_order ?? 0],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function updateDictionaryItem(pool, accessTokenHash, requestId, itemId, body) {
    const { rows } = await pool.query(
        `SELECT api_platform.update_dictionary_item(
            $1::bytea, $2::uuid, $3::bigint, $4::text, $5::text, $6::integer, $7::boolean, $8::integer
         ) AS result`,
        [
            accessTokenHash,
            requestId,
            itemId,
            body.label,
            body.description ?? null,
            body.sort_order ?? null,
            body.is_enabled ?? null,
            body.version,
        ],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}

export async function deleteDictionaryItem(pool, accessTokenHash, requestId, itemId, version) {
    const { rows } = await pool.query(
        'SELECT api_platform.delete_dictionary_item($1::bytea, $2::uuid, $3::bigint, $4::integer) AS result',
        [accessTokenHash, requestId, itemId, version],
    );
    return rows[0]?.result ?? { ok: false, error: 'INTERNAL_ERROR' };
}
