import axios from 'axios';

let getToken = () => null;
let onRefreshed = () => {};
let onLogout = () => {};

export const http = axios.create({ baseURL: '/api', timeout: 15000 });
export const refreshHttp = axios.create({
    baseURL: '/api',
    timeout: 15000,
    withCredentials: true,
});

export function attachAuth(tokenGetter, refreshedHandler, logoutHandler) {
    getToken = tokenGetter;
    onRefreshed = refreshedHandler;
    onLogout = logoutHandler;
}

http.interceptors.request.use((config) => {
    const token = getToken();
    if (token) {
        config.headers.Authorization = `Bearer ${token}`;
    }
    return config;
});

let refreshing = null;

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

        try {
            await refreshing;
        } catch (refreshError) {
            onLogout();
            return Promise.reject(refreshError);
        }

        return http(config);
    },
);
