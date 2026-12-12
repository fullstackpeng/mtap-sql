<template>
    <el-container class="app-shell">
        <el-aside
            :width="collapsed ? '64px' : '240px'"
            class="app-aside"
            :class="{ 'is-collapsed': collapsed }"
        >
            <div class="brand" :title="collapsed ? '平台管理系统' : ''">
                <AppIcon name="overview" class="brand-icon" />
                <span v-if="!collapsed">平台管理系统</span>
            </div>
            <el-menu
                :default-active="$route.path"
                :collapse="collapsed"
                class="side-menu"
                router
            >
                <el-menu-item index="/">
                    <AppIcon name="overview" />
                    <template #title>运营概览</template>
                </el-menu-item>
                <el-sub-menu index="tenants">
                    <template #title>
                        <AppIcon name="wms" />
                        <span>租户管理</span>
                    </template>
                    <el-menu-item index="/platform/tenants">租户列表</el-menu-item>
                    <el-menu-item index="/tenants/onboarding">开通审核</el-menu-item>
                </el-sub-menu>
                <el-sub-menu index="members">
                    <template #title>
                        <AppIcon name="user" />
                        <span>平台成员</span>
                    </template>
                    <el-menu-item index="/members" disabled>成员列表</el-menu-item>
                    <el-menu-item index="/invitations" disabled>邀请管理</el-menu-item>
                </el-sub-menu>
                <el-sub-menu index="rbac">
                    <template #title>
                        <AppIcon name="setting" />
                        <span>角色权限</span>
                    </template>
                    <el-menu-item index="/roles" disabled>角色管理</el-menu-item>
                    <el-menu-item index="/permissions" disabled>权限目录</el-menu-item>
                    <el-menu-item index="/menus" disabled>菜单目录</el-menu-item>
                </el-sub-menu>
                <el-sub-menu index="product">
                    <template #title>
                        <AppIcon name="db" />
                        <span>产品与套餐</span>
                    </template>
                    <el-menu-item index="/products" disabled>产品管理</el-menu-item>
                    <el-menu-item index="/features" disabled>功能与配额</el-menu-item>
                    <el-menu-item index="/plans" disabled>套餐版本</el-menu-item>
                </el-sub-menu>
                <el-sub-menu index="subscription">
                    <template #title>
                        <AppIcon name="dashboard" />
                        <span>订阅管理</span>
                    </template>
                    <el-menu-item index="/subscriptions" disabled>订阅列表</el-menu-item>
                    <el-menu-item index="/entitlements" disabled>权益调整</el-menu-item>
                </el-sub-menu>
                <el-sub-menu index="audit">
                    <template #title>
                        <AppIcon name="rfid" />
                        <span>审计与系统</span>
                    </template>
                    <el-menu-item index="/audit" disabled>审计日志</el-menu-item>
                    <el-menu-item index="/dictionaries">数据字典</el-menu-item>
                    <el-menu-item index="/parameters" disabled>系统参数</el-menu-item>
                </el-sub-menu>
            </el-menu>
            <router-link
                to="/settings"
                class="aside-foot"
                :title="collapsed ? '系统设置' : ''"
            >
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
                    <div class="tenant-chip"><AppIcon name="wms" /><span>平台运营</span></div>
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
                    <el-button text class="icon-button" @click="notReady('通知')"><AppIcon name="bell" /></el-button>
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
            <el-main class="app-main">
                <div class="tab-bar">
                    <span class="tab active"><AppIcon name="db" /> {{ $route.meta.title ?? '工作台' }}</span>
                </div>
                <router-view />
            </el-main>
        </el-container>
    </el-container>
</template>

<script>
import { ElMessage } from 'element-plus';
import AppIcon from '@/components/AppIcon.vue';
import { useAuthStore } from '@/stores/auth.js';
import { preferences, savePreferences } from '@/utils/preferences.js';

export default {
    name: 'AppLayout',
    components: { AppIcon },
    data() {
        return {
            auth: useAuthStore(),
            isFullscreen: false,
        };
    },
    computed: {
        initial() {
            return (this.auth.user?.display_name ?? 'P').slice(0, 1);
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
        this.onFullscreenChange();
    },
    beforeUnmount() {
        document.removeEventListener('fullscreenchange', this.onFullscreenChange);
    },
    methods: {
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
    min-height: 100vh;
    background: #f4f6fa;
}
.app-aside {
    display: flex;
    flex-direction: column;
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
    border-right: none;
    padding: 8px 0;
    overflow-x: hidden;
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
/* Element Plus 会给 el-menu-item 的图标套一层 tooltip trigger，图标在该层内偏右 4.5px，单独校正以对齐其余图标 */
.app-aside.is-collapsed .side-menu :deep(.el-menu-tooltip__trigger .app-icon) {
    transform: translateX(-4.5px);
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
    min-width: 0;
}
.app-header {
    height: 56px;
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
    padding: 16px 20px 32px;
}
.tab-bar {
    margin: -16px -20px 16px;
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
</style>
