<template>
    <el-container class="app-shell">
        <el-aside
            :width="collapsed ? '64px' : '240px'"
            class="app-aside"
            :class="{ 'is-collapsed': collapsed }"
        >
            <div class="brand" :title="collapsed ? '租户管理系统' : ''">
                <AppIcon name="overview" class="brand-icon" />
                <span v-if="!collapsed">租户管理系统</span>
            </div>
            <el-menu
                :default-active="$route.path"
                :collapse="collapsed"
                class="side-menu"
                router
            >
                <MenuTree v-for="node in auth.menuTree" :key="node.id" :node="node" />
            </el-menu>
            <router-link to="/settings" class="aside-foot" :title="collapsed ? '系统设置' : ''">
                <AppIcon name="setting" class="aside-foot-icon" />
                <span v-if="!collapsed">系统设置</span>
            </router-link>
        </el-aside>

        <el-container class="content-shell">
            <el-header class="app-header">
                <div class="header-left">
                    <el-button
                        text
                        class="icon-button collapse-toggle"
                        :title="collapsed ? '展开菜单' : '收起菜单'"
                        :aria-label="collapsed ? '展开菜单' : '收起菜单'"
                        @click="collapsed = !collapsed"
                    >
                        <AppIcon :name="collapsed ? 'menuUnfold' : 'menuFold'" class="toggle-icon" />
                    </el-button>
                    <el-breadcrumb separator="/">
                        <el-breadcrumb-item>概览</el-breadcrumb-item>
                        <el-breadcrumb-item>{{ $route.meta.title ?? '工作台' }}</el-breadcrumb-item>
                    </el-breadcrumb>
                </div>
                <div class="header-right">
                    <div class="tenant-chip"><AppIcon name="wms" /><span>{{ tenantLabel }}</span></div>
                    <div class="search-chip" @click="notReady('全局搜索')">
                        <AppIcon name="search" />
                        <span>搜索</span>
                        <kbd>Ctrl K</kbd>
                    </div>
                    <el-button text class="icon-button" title="系统设置" @click="$router.push({ name: 'settings' })">
                        <AppIcon name="setting" />
                    </el-button>
                    <el-button
                        text
                        class="icon-button"
                        :title="theme === 'dark' ? '切换为浅色主题' : '切换为深色主题'"
                        @click="toggleTheme"
                    >
                        <AppIcon :name="theme === 'dark' ? 'sun' : 'moon'" />
                    </el-button>
                    <el-button
                        text
                        class="icon-button"
                        :title="isFullscreen ? '退出全屏' : '全屏显示'"
                        @click="toggleFullscreen"
                    >
                        <AppIcon :name="isFullscreen ? 'fullscreenExit' : 'fullscreen'" />
                    </el-button>
                    <el-badge :value="unreadNotifications" :max="99" :hidden="unreadNotifications === 0" class="bell-badge">
                        <el-button text class="icon-button" @click="openNotifications"><AppIcon name="bell" /></el-button>
                    </el-badge>
                    <el-dropdown trigger="click" @command="onUserCommand">
                        <el-avatar :size="28" class="avatar avatar-menu" :title="`${auth.user?.display_name ?? '账号'} 菜单`">
                            {{ initial }}
                        </el-avatar>
                        <template #dropdown>
                            <el-dropdown-menu>
                                <el-dropdown-item command="profile">
                                    <AppIcon name="user" class="dropdown-icon" /> 个人资料
                                </el-dropdown-item>
                                <el-dropdown-item command="settings">
                                    <AppIcon name="setting" class="dropdown-icon" /> 系统设置
                                </el-dropdown-item>
                                <el-dropdown-item command="logout" divided>
                                    <AppIcon name="menu" class="dropdown-icon" /> 退出登录
                                </el-dropdown-item>
                            </el-dropdown-menu>
                        </template>
                    </el-dropdown>
                </div>
            </el-header>

            <div class="tab-bar">
                <span class="tab active"><AppIcon name="db" /> {{ $route.meta.title ?? '工作台' }}</span>
            </div>

            <el-main class="app-main">
                <router-view />
            </el-main>
        </el-container>
        <ReauthDialog ref="reauthDialog" />
        <NotificationDrawer ref="notificationDrawer" @changed="onNotificationsChanged" />
    </el-container>
</template>

<script>
import { ElMessage } from 'element-plus';
import AppIcon from '@/components/AppIcon.vue';
import MenuTree from '@/components/MenuTree.vue';
import NotificationDrawer from '@/components/NotificationDrawer.vue';
import ReauthDialog from '@/components/ReauthDialog.vue';
import { useAuthStore } from '@/stores/auth.js';
import { preferences, savePreferences } from '@/utils/preferences.js';
import { getUnreadCount } from '@/api/notifications';

export default {
    name: 'TenantAppLayout',
    components: { AppIcon, MenuTree, ReauthDialog, NotificationDrawer },
    data() {
        return {
            auth: useAuthStore(),
            isFullscreen: false,
            unreadNotifications: 0,
            notificationTimer: null,
        };
    },
    computed: {
        initial() {
            return (this.auth.user?.display_name ?? 'T').slice(0, 1);
        },
        tenantLabel() {
            return this.auth.currentTenant?.tenant_id
                ? `租户 ${this.auth.currentTenant.tenant_id}`
                : '请选择租户';
        },
        theme() {
            return preferences.theme;
        },
        collapsed: {
            get() {
                return preferences.sidebarCollapsed;
            },
            set(value) {
                preferences.sidebarCollapsed = value;
                savePreferences();
            },
        },
    },
    mounted() {
        document.addEventListener('fullscreenchange', this.onFullscreenChange);
        window.addEventListener('auth:reauth-required', this.onReauthRequired);
        this.loadUnreadNotifications();
        this.notificationTimer = window.setInterval(() => this.loadUnreadNotifications(), 60000);
        this.onFullscreenChange();
    },
    beforeUnmount() {
        document.removeEventListener('fullscreenchange', this.onFullscreenChange);
        window.removeEventListener('auth:reauth-required', this.onReauthRequired);
        if (this.notificationTimer) {
            window.clearInterval(this.notificationTimer);
            this.notificationTimer = null;
        }
    },
    methods: {
        onReauthRequired() {
            this.$refs.reauthDialog?.open();
        },
        tenantId() {
            return this.auth.currentTenant?.tenant_id ?? this.auth.tenants?.[0]?.id ?? null;
        },
        async loadUnreadNotifications() {
            const tenantId = this.tenantId();
            if (!tenantId) {
                this.unreadNotifications = 0;
                return;
            }
            try {
                const response = await getUnreadCount(tenantId);
                this.unreadNotifications = Number(response.data.data.unread ?? 0);
            } catch {
                this.unreadNotifications = 0;
            }
        },
        openNotifications() {
            this.$refs.notificationDrawer?.open();
        },
        onNotificationsChanged(unread) {
            this.unreadNotifications = Number(unread ?? 0);
        },
        notReady(name) {
            ElMessage.info(`${name}暂未实现`);
        },
        toggleTheme() {
            preferences.theme = preferences.theme === 'dark' ? 'light' : 'dark';
            savePreferences();
        },
        onFullscreenChange() {
            this.isFullscreen = Boolean(document.fullscreenElement);
        },
        async toggleFullscreen() {
            try {
                if (document.fullscreenElement) {
                    await document.exitFullscreen();
                } else {
                    await document.documentElement.requestFullscreen();
                }
            } catch {
                ElMessage.warning('浏览器不支持或未允许全屏');
            }
        },
        onUserCommand(command) {
            if (command === 'profile') {
                this.$router.push({ name: 'profile' });
            } else if (command === 'settings') {
                this.$router.push({ name: 'settings' });
            } else if (command === 'logout') {
                this.onLogout();
            }
        },
        async onLogout() {
            await this.auth.logout();
            this.$router.push({ name: 'login' });
        },
    },
};
</script>

<style scoped>
.app-shell {
    height: 100vh;
    overflow: hidden;
    background: #f4f6fa;
}
.app-aside {
    display: flex;
    flex-direction: column;
    height: 100vh;
    overflow: hidden;
    background: #ffffff;
    border-right: 1px solid var(--app-border);
    transition: width 0.25s ease;
}
.brand {
    height: 56px;
    flex: none;
    display: flex;
    align-items: center;
    gap: 10px;
    padding: 0 20px;
    color: var(--app-primary);
    font-size: 18px;
    font-weight: 700;
    border-bottom: 1px solid var(--app-border);
    white-space: nowrap;
}
.brand-icon {
    width: 22px;
    height: 22px;
    flex: none;
}
.side-menu {
    flex: 1;
    width: 100%;
    min-height: 0;
    border-right: none;
    padding: 8px 0;
    overflow-x: hidden;
    overflow-y: auto;
    overscroll-behavior: contain;
    scrollbar-gutter: stable;
}
.side-menu.el-menu--collapse {
    width: 100%;
}
.side-menu :deep(.el-menu-item),
.side-menu :deep(.el-sub-menu__title) {
    height: 44px;
    line-height: 44px;
    margin: 0 8px 4px;
    border-radius: 8px;
}
.side-menu :deep(.el-menu-item.is-active) {
    background: #eaf2ff;
    font-weight: 600;
}
.side-menu :deep(.app-icon) {
    flex: none;
    transition: width 0.25s ease, height 0.25s ease, transform 0.25s ease;
}
.app-aside.is-collapsed .brand,
.app-aside.is-collapsed .aside-foot {
    justify-content: center;
    padding: 0;
}
.app-aside.is-collapsed .brand-icon,
.app-aside.is-collapsed .aside-foot-icon,
.app-aside.is-collapsed .side-menu :deep(.app-icon) {
    width: 24px;
    height: 24px;
}
/* Element Plus 折叠态 tooltip trigger 内的图标偏右，按实际渲染校正以对齐其余图标 */
.app-aside.is-collapsed .side-menu :deep(.el-menu-tooltip__trigger .app-icon) {
    transform: translateX(-7.5px);
}
.app-aside.is-collapsed .side-menu :deep(.el-menu-item),
.app-aside.is-collapsed .side-menu :deep(.el-sub-menu__title) {
    height: 48px;
    line-height: 48px;
    margin: 0 4px 6px;
    padding: 0 !important;
    justify-content: center;
}
.aside-foot {
    height: 48px;
    flex: none;
    display: flex;
    align-items: center;
    gap: 10px;
    padding: 0 20px;
    color: #909399;
    border-top: 1px solid var(--app-border);
    white-space: nowrap;
    cursor: pointer;
}
.aside-foot:hover {
    color: var(--app-primary);
    background: #f5f8ff;
}
.content-shell {
    height: 100vh;
    min-height: 0;
    min-width: 0;
    display: flex;
    flex-direction: column;
}
.app-header {
    height: 56px;
    flex: none;
    display: flex;
    align-items: center;
    justify-content: space-between;
    padding: 0 20px;
    background: #ffffff;
    border-bottom: 1px solid var(--app-border);
}
.header-left,
.header-right {
    display: flex;
    align-items: center;
    gap: 12px;
}
.icon-button {
    padding: 6px;
    color: #606266;
}
.collapse-toggle {
    padding: 8px;
}
.toggle-icon {
    width: 20px;
    height: 20px;
}
.tenant-chip,
.search-chip {
    display: flex;
    align-items: center;
    gap: 6px;
    height: 30px;
    padding: 0 10px;
    border: 1px solid var(--app-border);
    border-radius: 15px;
    color: #606266;
    font-size: 12px;
    background: #fafafa;
}
.tenant-chip {
    background: #eaf2ff;
    border-color: #d6e5ff;
    color: var(--app-primary);
}
.search-chip {
    cursor: pointer;
}
.search-chip kbd {
    margin-left: 6px;
    padding: 1px 4px;
    border: 1px solid #dcdfe6;
    border-radius: 4px;
    font-size: 10px;
    color: #a8abb2;
    background: #ffffff;
}
.avatar {
    background: linear-gradient(135deg, #409eff, #7b5cff);
    color: #ffffff;
    font-size: 12px;
}
.avatar-menu {
    cursor: pointer;
}
.dropdown-icon {
    width: 16px;
    height: 16px;
    margin-right: 6px;
    vertical-align: -3px;
}
.app-main {
    flex: 1;
    min-height: 0;
    padding: 16px 20px 32px;
    overflow-y: auto;
    overscroll-behavior: contain;
    scrollbar-gutter: stable;
}
.tab-bar {
    flex: none;
    padding: 0 20px;
    height: 40px;
    display: flex;
    align-items: center;
    background: #ffffff;
    border-bottom: 1px solid var(--app-border);
}
.tab {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    height: 40px;
    padding: 0 14px;
    font-size: 13px;
    color: #606266;
}
.tab.active {
    color: var(--app-primary);
    border-bottom: 2px solid var(--app-primary);
    font-weight: 600;
}
.side-menu::-webkit-scrollbar,
.app-main::-webkit-scrollbar {
    width: 6px;
    height: 6px;
}
.side-menu::-webkit-scrollbar-thumb,
.app-main::-webkit-scrollbar-thumb {
    background: #c0c4cc;
    border-radius: 3px;
}
.side-menu::-webkit-scrollbar-track,
.app-main::-webkit-scrollbar-track {
    background: transparent;
}
</style>
