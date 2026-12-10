<template>
    <el-container class="app-shell">
        <el-aside :width="collapsed ? '64px' : '240px'" class="app-aside">
            <div class="brand">{{ collapsed ? 'T' : '租户端' }}</div>
            <el-menu
                :default-active="$route.path"
                :collapse="collapsed"
                router
                background-color="#001529"
                text-color="#c0c4cc"
                active-text-color="#409EFF"
            >
                <el-menu-item index="/">
                    <span>{{ collapsed ? '概' : '我的工作台' }}</span>
                </el-menu-item>
                <el-menu-item v-for="item in menus" :key="item.key" :index="item.path">
                    <span>{{ collapsed ? '页' : item.title }}</span>
                </el-menu-item>
            </el-menu>
        </el-aside>
        <el-container>
            <el-header class="app-header">
                <div class="header-left">
                    <el-button text @click="collapsed = !collapsed">
                        {{ collapsed ? '展开' : '收起' }}
                    </el-button>
                    <span class="page-title">{{ $route.meta.title ?? '租户端' }}</span>
                </div>
                <div class="header-right">
                    <span class="user-name">{{ auth.user?.display_name ?? '未登录' }}</span>
                    <el-button size="small" @click="onLogout">退出</el-button>
                </div>
            </el-header>
            <el-main class="app-main">
                <router-view />
            </el-main>
        </el-container>
    </el-container>
</template>

<script>
import { useAuthStore } from '@/stores/auth.js';

export default {
    name: 'AppLayout',
    data() {
        return {
            auth: useAuthStore(),
            collapsed: false,
        };
    },
    computed: {
        menus() {
            return (this.auth.menu ?? []).map((key) => ({
                key,
                path: key.replace('.', '/'),
                title: key,
            }));
        },
    },
    methods: {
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
}
.app-aside {
    background-color: #001529;
    transition: width 0.2s;
}
.brand {
    height: 56px;
    line-height: 56px;
    color: #ffffff;
    font-size: 20px;
    text-align: center;
    background-color: #002140;
}
.app-header {
    height: 56px;
    display: flex;
    align-items: center;
    justify-content: space-between;
    border-bottom: 1px solid var(--app-border);
    background: #ffffff;
}
.header-left,
.header-right {
    display: flex;
    align-items: center;
    gap: 16px;
}
.page-title {
    font-size: 20px;
}
.user-name {
    font-size: 14px;
}
.app-main {
    padding: 24px;
    background: var(--app-bg);
}
</style>
