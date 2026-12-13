import { defineStore } from 'pinia';
import {
    getCurrentUser,
    login as loginRequest,
    logout as logoutRequest,
    verifyMfa as verifyMfaRequest,
} from '@/api/auth';
import {
    getMembership,
    getMyMenus,
    getMyPermissions,
    listMyTenants,
} from '@/api/tenant';
import { refreshSession } from '@/utils/http';
import { clearSessionFlag, markSession } from '@/utils/session-flag.js';

function collectMenuKeys(nodes, target = []) {
    for (const node of nodes ?? []) {
        if (node.component_key) target.push(node.component_key);
        collectMenuKeys(node.children, target);
    }
    return target;
}

export const useAuthStore = defineStore('auth', {
    state: () => ({
        accessToken: null,
        expiresAt: null,
        user: null,
        permissions: [],
        menu: [],
        menuTree: [],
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
            this.expiresAt = data?.expires_at ?? null;
            if (this.accessToken) markSession();
        },

        async silentRefresh() {
            try {
                await refreshSession();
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
            const tenants = await listMyTenants();
            this.tenants = tenants.data.data.tenants ?? [];
            if (!this.currentTenant && this.tenants[0]) {
                await this.selectTenant(this.tenants[0].id);
            } else if (!this.tenants.length) {
                this.permissions = [];
                this.menu = [];
                this.menuTree = [];
            }
        },

        async selectTenant(tenantId) {
            const response = await getMembership(tenantId);
            this.currentTenant = response.data.data;
            await this.loadAccess();
        },

        async loadAccess() {
            const tenantId = this.currentTenant?.tenant_id;
            if (!tenantId) {
                this.permissions = [];
                this.menu = [];
                this.menuTree = [];
                return;
            }
            const [permissionsResponse, menusResponse] = await Promise.all([
                getMyPermissions(tenantId),
                getMyMenus(tenantId),
            ]);
            const permissions = permissionsResponse.data.data;
            const menus = menusResponse.data.data;
            this.permissions = permissions.ok ? permissions.permissions ?? [] : [];
            this.menuTree = menus.ok ? menus.menu_tree ?? [] : [];
            this.menu = collectMenuKeys(this.menuTree);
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
            this.currentTenant = null;
        },
    },
});
