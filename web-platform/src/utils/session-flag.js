// 仅标记“本浏览器曾建立会话”，用于区分首次访问与会话过期。
// 不存储令牌或任何敏感数据，Access Token 仍只在内存。
const KEY = 'platform.session-active';

export function markSession() {
    localStorage.setItem(KEY, '1');
}

export function clearSessionFlag() {
    localStorage.removeItem(KEY);
}

export function hasSessionFlag() {
    return localStorage.getItem(KEY) === '1';
}
