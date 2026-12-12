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

http.interceptors.request.use((config) => {
    const token = getToken();
    if (token) {
        config.headers.Authorization = `Bearer ${token}`;
    }
    return config;
});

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
