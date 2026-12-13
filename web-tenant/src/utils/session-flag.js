const STORAGE_KEY = 'tenant.session-active';

export function markSession() {
    try {
        localStorage.setItem(STORAGE_KEY, '1');
    } catch {
        // 本地存储不可用时忽略，不影响会话本身。
    }
}

export function hasSessionFlag() {
    try {
        return localStorage.getItem(STORAGE_KEY) === '1';
    } catch {
        return false;
    }
}

export function clearSessionFlag() {
    try {
        localStorage.removeItem(STORAGE_KEY);
    } catch {
        // 忽略。
    }
}
