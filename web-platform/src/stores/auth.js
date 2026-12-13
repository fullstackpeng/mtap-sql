import { defineStore } from 'pinia';
import {
    getCurrentUser,
    login as loginRequest,
    logout as logoutRequest,
    verifyMfa as verifyMfaRequest,
} from '@/api/auth';
import { getMe } from '@/api/platform';
import { refreshHttp } from '@/utils/http';
import { clearSessionFlag, markSession } from '@/utils/session-flag.js';

export const useAuthStore = defineStore('auth', {
    state: () => ({
        accessToken: null,
        expiresAt: null,
        user: null,
        permissions: [],
        menu: [],
        menuTree: [],
        tenants: [],
        audience: 'platform',
    }),

    getters: {
        isAuthenticated: (state) => Boolean(state.accessToken),
    },

    actions: {
        applyTokens(data) {
            this.accessToken = data?.access_token ?? null;
            this.expiresAt = data?.expires_at ?? null;
            if (this.accessToken) markSession();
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
            const data = response.data.data;
            if (data?.mfa_required) {
                return data;
            }
            this.applyTokens(data);
            await this.fetchMe();
            return data;
        },

        async verifyMfa(mfaTicket, assertion) {
            const response = await verifyMfaRequest({
                mfa_ticket: mfaTicket,
                response: assertion,
            });
            this.applyTokens(response.data.data);
            await this.fetchMe();
        },

        async fetchMe() {
            const me = await getCurrentUser();
            this.user = me.data.data;
            const platformMe = await getMe();
            this.permissions = platformMe.data.data.permissions ?? [];
            this.menu = platformMe.data.data.menu ?? [];
            this.menuTree = platformMe.data.data.menu_tree ?? [];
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
            clearSessionFlag();
            this.accessToken = null;
            this.expiresAt = null;
            this.user = null;
            this.permissions = [];
            this.menu = [];
            this.menuTree = [];
            this.tenants = [];
        },
    },
});
