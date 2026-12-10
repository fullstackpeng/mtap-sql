import { createRouter, createWebHistory } from 'vue-router';
import AppLayout from '@/layouts/AppLayout.vue';
import AuthLayout from '@/layouts/AuthLayout.vue';
import Forbidden from '@/views/Forbidden.vue';
import Home from '@/views/Home.vue';
import Login from '@/views/Login.vue';
import NotFound from '@/views/NotFound.vue';
import { useAuthStore } from '@/stores/auth.js';
import { resolveView, viewKeys, viewMeta } from './viewMap.js';

const router = createRouter({
    history: createWebHistory(),
    routes: [
        {
            path: '/login',
            component: AuthLayout,
            children: [
                { path: '', name: 'login', component: Login, meta: { public: true } },
            ],
        },
        {
            path: '/',
            component: AppLayout,
            name: 'app',
            children: [
                { path: '', name: 'home', component: Home, meta: { title: '运营概览' } },
                { path: '403', name: 'forbidden', component: Forbidden },
                { path: '404', name: 'not-found', component: NotFound },
            ],
        },
        { path: '/:pathMatch(.*)*', redirect: '/404' },
    ],
});

export function syncDynamicRoutes(keys) {
    for (const key of keys ?? []) {
        if (!viewKeys.includes(key) || router.hasRoute(key)) continue;
        const component = resolveView(key);
        if (!component) continue;
        router.addRoute('app', {
            path: key.replace('.', '/'),
            name: key,
            component,
            meta: { title: viewMeta[key] ?? key, permission: key },
        });
    }
}

router.beforeEach(async (to) => {
    const auth = useAuthStore();

    if (to.meta.public) {
        return auth.accessToken ? { name: 'home' } : true;
    }

    if (!auth.accessToken) {
        const restored = await auth.silentRefresh();
        if (!restored) return { name: 'login' };
    }

    if (!auth.user) {
        try {
            await auth.fetchMe();
        } catch {
            auth.clear();
            return { name: 'login' };
        }
    }

    syncDynamicRoutes(auth.menu);
    return true;
});

export default router;
