import { reactive } from 'vue';

// 仅保存非敏感界面偏好，不保存令牌或业务数据。
const STORAGE_KEY = 'platform.preferences';
const defaults = {
    sidebarCollapsed: false,
    pageSize: 20,
    theme: 'light',
};

function load() {
    try {
        const raw = localStorage.getItem(STORAGE_KEY);
        if (!raw) return { ...defaults };
        const parsed = JSON.parse(raw);
        return {
            sidebarCollapsed:
                typeof parsed.sidebarCollapsed === 'boolean'
                    ? parsed.sidebarCollapsed
                    : defaults.sidebarCollapsed,
            pageSize: [10, 20, 50, 100].includes(parsed.pageSize)
                ? parsed.pageSize
                : defaults.pageSize,
            theme: parsed.theme === 'dark' ? 'dark' : 'light',
        };
    } catch {
        return { ...defaults };
    }
}

export const preferences = reactive(load());

export function savePreferences() {
    localStorage.setItem(
        STORAGE_KEY,
        JSON.stringify({
            sidebarCollapsed: preferences.sidebarCollapsed,
            pageSize: preferences.pageSize,
            theme: preferences.theme,
        }),
    );
}

export function resetPreferences() {
    preferences.sidebarCollapsed = defaults.sidebarCollapsed;
    preferences.pageSize = defaults.pageSize;
    preferences.theme = defaults.theme;
    savePreferences();
}
