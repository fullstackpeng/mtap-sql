import axios from 'axios';

let getToken = () => null;
let onRefreshed = () => {};
let onExpired = () => {};

export const http = axios.create({ baseURL: '/api', timeout: 15000 });
export const refreshHttp = axios.create({
    baseURL: '/api',
    timeout: 15000,
    withCredentials: true,
});

export function attachAuth(tokenGetter, refreshedHandler, expiredHandler) {
    getToken = tokenGetter;
    onRefreshed = refreshedHandler;
    onExpired = expiredHandler;
}

function readCookie(name) {
    const prefix = `${name}=`;
    return (
        document.cookie
            .split(';')
            .map((item) => item.trim())
            .find((item) => item.startsWith(prefix))
            ?.slice(prefix.length) ?? ''
    );
}

function attachCsrfHeader(config) {
    const url = config.url ?? '';
    if (config.method?.toLowerCase() === 'post' && (url.includes('/auth/refresh') || url.includes('/auth/logout'))) {
        const token = readCookie('csrf_token');
        if (token) {
            config.headers['X-CSRF-Token'] = token;
        }
    }
    return config;
}

http.interceptors.request.use((config) => {
    const token = getToken();
    if (token) {
        config.headers.Authorization = `Bearer ${token}`;
    }
    return attachCsrfHeader(config);
});

refreshHttp.interceptors.request.use(attachCsrfHeader);

let refreshing = null;

// 跨请求 single-flight：同一时刻只发一次刷新，失败时通知外层提示并清理会话。
export function refreshSession() {
    if (!refreshing) {
        refreshing = refreshHttp
            .post('/auth/refresh')
            .then((response) => {
                onRefreshed(response.data.data);
                return response;
            })
            .finally(() => {
                refreshing = null;
            });
    }
    return refreshing;
}

http.interceptors.response.use(
    (response) => response,
    async (error) => {
        if (error.response?.data?.code === 'STALE_CREDENTIAL') {
            window.dispatchEvent(new CustomEvent('auth:reauth-required'));
        }
        const config = error.config;
        if (
            error.response?.status !== 401 ||
            !config ||
            config._retry ||
            config.url?.includes('/auth/refresh')
        ) {
            return Promise.reject(error);
        }

        config._retry = true;
        try {
            await refreshSession();
        } catch (refreshError) {
            onExpired();
            return Promise.reject(refreshError);
        }

        return http(config);
    },
);
