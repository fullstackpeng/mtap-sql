import { ElMessage } from 'element-plus';
import { createRouter, createWebHistory } from 'vue-router';
import AppLayout from '@/layouts/AppLayout.vue';
import AuthLayout from '@/layouts/AuthLayout.vue';
import AuditLog from '@/views/AuditLog.vue';
import Dictionaries from '@/views/Dictionaries.vue';
import Forbidden from '@/views/Forbidden.vue';
import Home from '@/views/Home.vue';
import Login from '@/views/Login.vue';
import NotFound from '@/views/NotFound.vue';
import InvitationList from '@/views/InvitationList.vue';
import MemberList from '@/views/MemberList.vue';
import MenuList from '@/views/MenuList.vue';
import PermissionList from '@/views/PermissionList.vue';
import ProductList from '@/views/ProductList.vue';
import FeatureQuotaList from '@/views/FeatureQuotaList.vue';
import PlanList from '@/views/PlanList.vue';
import Profile from '@/views/Profile.vue';
import RoleList from '@/views/RoleList.vue';
import TenantOnboarding from '@/views/TenantOnboarding.vue';
import SecurityEvents from '@/views/SecurityEvents.vue';
import Settings from '@/views/Settings.vue';
import SubscriptionList from '@/views/SubscriptionList.vue';
import Entitlements from '@/views/Entitlements.vue';
import MailSettings from '@/views/MailSettings.vue';
import FileStorage from '@/views/FileStorage.vue';
import OutboxList from '@/views/OutboxList.vue';
import Announcements from '@/views/Announcements.vue';
import IotSupervision from '@/views/IotSupervision.vue';
import { useAuthStore } from '@/stores/auth.js';
import { hasSessionFlag } from '@/utils/session-flag.js';
import { resolveView, viewKeys, viewMeta } from './viewMap.js';

// 静态注册白名单视图，使刷新深层 URL 时首次路由匹配就能命中。
// 菜单只负责展示入口，实际访问仍由下面的 permission 守卫与服务端 RBAC 控制。
const viewRoutes = viewKeys.map((key) => ({
    path: key.replace('.', '/'),
    name: key,
    component: resolveView(key),
    meta: { title: viewMeta[key] ?? key, permission: key },
}));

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
                ...viewRoutes,
                { path: 'tenants/onboarding', name: 'onboarding', component: TenantOnboarding, meta: { title: '开通审核' } },
                {
                    path: 'products',
                    name: 'products',
                    component: ProductList,
                    meta: { title: '产品管理', permission: 'platform.products' },
                },
                {
                    path: 'features',
                    name: 'features',
                    component: FeatureQuotaList,
                    meta: { title: '功能与配额', permission: 'platform.features' },
                },
                {
                    path: 'plans',
                    name: 'plans',
                    component: PlanList,
                    meta: { title: '套餐版本', permission: 'platform.plans' },
                },
                {
                    path: 'subscriptions',
                    name: 'subscriptions',
                    component: SubscriptionList,
                    meta: { title: '订阅列表', permission: 'platform.subscriptions' },
                },
                {
                    path: 'entitlements',
                    name: 'entitlements',
                    component: Entitlements,
                    meta: { title: '权益调整', permission: 'platform.entitlements' },
                },
                { path: 'members', name: 'members', component: MemberList, meta: { title: '成员列表' } },
                { path: 'invitations', name: 'invitations', component: InvitationList, meta: { title: '邀请管理' } },
                { path: 'roles', name: 'roles', component: RoleList, meta: { title: '角色列表' } },
                { path: 'permissions', name: 'permissions', component: PermissionList, meta: { title: '权限目录' } },
                { path: 'menus', name: 'menus', component: MenuList, meta: { title: '菜单目录' } },
                { path: 'profile', name: 'profile', component: Profile, meta: { title: '个人资料' } },
                { path: 'settings', name: 'settings', component: Settings, meta: { title: '系统设置' } },
                { path: 'dictionaries', name: 'dictionaries', component: Dictionaries, meta: { title: '数据字典' } },
                { path: 'mail-settings', name: 'mail-settings', component: MailSettings, meta: { title: '邮件设置', permission: 'platform.mail.settings' } },
                { path: 'storage', name: 'storage', component: FileStorage, meta: { title: '文件存储', permission: 'platform.storage' } },
                { path: 'outbox', name: 'outbox', component: OutboxList, meta: { title: 'Outbox 队列', permission: 'platform.outbox' } },
                { path: 'announcements', name: 'announcements', component: Announcements, meta: { title: '公告', permission: 'platform.announcements' } },
                { path: 'iot', name: 'iot', component: IotSupervision, meta: { title: 'IoT 网关监管', permission: 'platform.iot' } },
                { path: 'audit', name: 'audit', component: AuditLog, meta: { title: '审计日志' } },
                { path: 'audit/security', name: 'audit-security', component: SecurityEvents, meta: { title: '安全事件' } },
                { path: '403', name: 'forbidden', component: Forbidden },
                { path: '404', name: 'not-found', component: NotFound },
            ],
        },
        { path: '/:pathMatch(.*)*', redirect: '/404' },
    ],
});

router.beforeEach(async (to) => {
    const auth = useAuthStore();

    if (to.meta.public) {
        return auth.accessToken ? { name: 'home' } : true;
    }

    const hadSession = hasSessionFlag();

    if (!auth.accessToken) {
        const restored = await auth.silentRefresh();
        if (!restored) {
            if (hadSession) {
                ElMessage.warning('登录已过期，请重新登录');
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
            ElMessage.warning('登录已过期，请重新登录');
            return { name: 'login' };
        }
    }

    if (to.meta.permission && !auth.menu.includes(to.meta.permission)) {
        return { name: 'forbidden' };
    }

    return true;
});

export default router;
