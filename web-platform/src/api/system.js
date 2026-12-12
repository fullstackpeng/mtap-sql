import { http } from '@/utils/http';

export function listDictionaries(includeDisabled = false, params = {}) {
    return http.get('/platform/dictionaries', { params: { include_disabled: includeDisabled, ...params } });
}

export function dictionaryItems(code) {
    return http.get(`/platform/dictionaries/${code}/items`);
}

export function createDictionaryItem(code, payload) {
    return http.post(`/platform/dictionaries/${code}/items`, payload);
}

export function updateDictionaryItem(id, payload) {
    return http.patch(`/platform/dictionary-items/${id}`, payload);
}

export function deleteDictionaryItem(id, version) {
    return http.delete(`/platform/dictionary-items/${id}`, { params: { version } });
}
