import { defineStore } from 'pinia';
import { getCurrentUser, login as loginRequest, logout as logoutRequest } from '@/api/auth';
import { getMembership, listMyTenants } from '@/api/tenant';
import { refreshHttp } from '@/utils/http';

export const useAuthStore = defineStore('auth', {
    state: () => ({
        accessToken: null,
        user: null,
        permissions: [],
        menu: [],
        tenants: [],
        currentTenant: null,
        audience: 'tenant',
    }),

    getters: {
        isAuthenticated: (state) => Boolean(state.accessToken),
    },

    actions: {
        applyTokens(data) {
            this.accessToken = data?.access_token ?? null;
        },

        async silentRefresh() {
            try {
                const response = await refreshHttp.post('/auth/refresh');
                this.applyTokens(response.data.data);
                return true;
            } catch {
                return false;
            }
        },

        async login(username, password) {
            const response = await loginRequest({
                username,
                password,
                audience: this.audience,
            });
            this.applyTokens(response.data.data);
            await this.fetchMe();
        },

        async fetchMe() {
            const me = await getCurrentUser();
            this.user = me.data.data;
            const tenants = await listMyTenants();
            this.tenants = tenants.data.data.tenants ?? [];
            this.menu = ['tenant.overview'];
        },

        async selectTenant(tenantId) {
            const response = await getMembership(tenantId);
            this.currentTenant = response.data.data;
        },

        async logout() {
            try {
                await logoutRequest();
            } catch {
                // 即使后端失败，也清理本地状态。
            }
            this.clear();
        },

        clear() {
            this.accessToken = null;
            this.user = null;
            this.permissions = [];
            this.menu = [];
            this.tenants = [];
            this.currentTenant = null;
        },
    },
});
