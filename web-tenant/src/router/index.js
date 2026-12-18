import { ElMessage } from 'element-plus';
import { createRouter, createWebHistory } from 'vue-router';
import AppLayout from '@/layouts/AppLayout.vue';
import AuthLayout from '@/layouts/AuthLayout.vue';
import Forbidden from '@/views/Forbidden.vue';
import Home from '@/views/Home.vue';
import Login from '@/views/Login.vue';
import NotFound from '@/views/NotFound.vue';
import Profile from '@/views/Profile.vue';
import Settings from '@/views/Settings.vue';
import Subscription from '@/views/Subscription.vue';
import Entitlements from '@/views/Entitlements.vue';
import RoleList from '@/views/RoleList.vue';
import MemberGrants from '@/views/MemberGrants.vue';
import RbacEvents from '@/views/RbacEvents.vue';
import DepartmentList from '@/views/DepartmentList.vue';
import PositionList from '@/views/PositionList.vue';
import AuditEvents from '@/views/AuditEvents.vue';
import Onboarding from '@/views/Onboarding.vue';
import Announcements from '@/views/Announcements.vue';
import IotGateways from '@/views/IotGateways.vue';
import IotDevices from '@/views/IotDevices.vue';
import IotProcessing from '@/views/IotProcessing.vue';
import IotAlerts from '@/views/IotAlerts.vue';
import IotTags from '@/views/IotTags.vue';
import IotValues from '@/views/IotValues.vue';
import { useAuthStore } from '@/stores/auth.js';
import { hasSessionFlag } from '@/utils/session-flag.js';
import { resolveView, viewKeys } from './viewMap.js';

const SESSION_EXPIRED = '登录已过期，请重新登录';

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
            path: '/onboarding',
            name: 'onboarding',
            component: Onboarding,
            meta: { public: true },
        },
        {
            path: '/',
            component: AppLayout,
            name: 'app',
            children: [
                {
                    path: '',
                    name: 'home',
                    component: Home,
                    meta: { title: '我的工作台', permission: 'tenant.overview' },
                },
                {
                    path: 'subscription',
                    name: 'subscription',
                    component: Subscription,
                    meta: { title: '当前订阅', permission: 'tenant.subscription.current' },
                },
                {
                    path: 'entitlements',
                    name: 'entitlements',
                    component: Entitlements,
                    meta: { title: '权益与用量', permission: 'tenant.subscription.entitlements' },
                },
                {
                    path: 'departments',
                    name: 'departments',
                    component: DepartmentList,
                    meta: { title: '部门管理', permission: 'tenant.organization.departments' },
                },
                {
                    path: 'positions',
                    name: 'positions',
                    component: PositionList,
                    meta: { title: '岗位管理', permission: 'tenant.organization.positions' },
                },
                {
                    path: 'announcements',
                    name: 'announcements',
                    component: Announcements,
                    meta: { title: '公告', permission: 'tenant.announcements' },
                },
                {
                    path: 'iot/gateways',
                    name: 'iot-gateways',
                    component: IotGateways,
                    meta: { title: '网关管理', permission: 'tenant.iot.gateways' },
                },
                {
                    path: 'iot/devices',
                    name: 'iot-devices',
                    component: IotDevices,
                    meta: { title: '设备管理', permission: 'tenant.iot.devices' },
                },
                {
                    path: 'iot/tags',
                    name: 'iot-tags',
                    component: IotTags,
                    meta: { title: '标签预设', permission: 'tenant.iot.tags' },
                },
                {
                    path: 'iot/processing',
                    name: 'iot-processing',
                    component: IotProcessing,
                    meta: { title: '数据加工', permission: 'tenant.iot.processing' },
                },
                {
                    path: 'iot/alerts',
                    name: 'iot-alerts',
                    component: IotAlerts,
                    meta: { title: '数据告警', permission: 'tenant.iot.alerts' },
                },
                {
                    path: 'iot/values',
                    name: 'iot-values',
                    component: IotValues,
                    meta: { title: '数据监控', permission: 'tenant.iot.values' },
                },
                {
                    path: 'roles',
                    name: 'roles',
                    component: RoleList,
                    meta: { title: '角色管理', permission: 'tenant.rbac.roles' },
                },
                {
                    path: 'grants',
                    name: 'grants',
                    component: MemberGrants,
                    meta: { title: '成员授权', permission: 'tenant.rbac.grants' },
                },
                {
                    path: 'rbac-events',
                    name: 'rbac-events',
                    component: RbacEvents,
                    meta: { title: '授权事件', permission: 'tenant.rbac.events' },
                },
                {
                    path: 'audit',
                    name: 'audit-events',
                    component: AuditEvents,
                    meta: { title: '审计事件', permission: 'tenant.audit.events' },
                },
                { path: 'profile', name: 'profile', component: Profile, meta: { title: '个人资料' } },
                { path: 'settings', name: 'settings', component: Settings, meta: { title: '系统设置' } },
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
            meta: { title: key, permission: key },
        });
    }
}

router.beforeEach(async (to) => {
    const auth = useAuthStore();

    if (to.meta.public) {
        if (to.name === 'onboarding') {
            return true;
        }
        if (to.name === 'login' && to.query.invite) {
            return true;
        }
        return auth.accessToken ? { name: 'home' } : true;
    }

    const hadSession = hasSessionFlag();

    if (!auth.accessToken) {
        const restored = await auth.silentRefresh();
        if (!restored) {
            if (hadSession) {
                ElMessage.warning(SESSION_EXPIRED);
                auth.clear();
            }
            return { name: 'login' };
        }
    }

    if (!auth.user) {
        try {
            await auth.fetchMe();
        } catch {
            auth.clear();
            ElMessage.warning(SESSION_EXPIRED);
            return { name: 'login' };
        }
    }

    syncDynamicRoutes(auth.menu);

    if (to.meta.permission && !auth.menu.includes(to.meta.permission)) {
        return { name: 'forbidden' };
    }

    return true;
});

export default router;
