<template>
    <div class="settings-page">
        <el-card class="settings-card">
            <template #header>
                <div class="card-title">系统设置</div>
            </template>

            <el-alert
                class="notice"
                type="info"
                :closable="false"
                show-icon
                title="以下为本地界面偏好与会话信息；全局系统参数接口尚未开放，暂不支持服务端持久化。"
            />

            <section class="section">
                <h3 class="section-title">界面偏好</h3>
                <div class="setting-row">
                    <div>
                        <div class="row-title">默认收起侧边栏</div>
                        <div class="row-sub">登录后侧边栏以图标模式展示</div>
                    </div>
                    <el-switch v-model="prefs.sidebarCollapsed" @change="save" />
                </div>
                <div class="setting-row">
                    <div>
                        <div class="row-title">列表每页条数</div>
                        <div class="row-sub">作为租户列表的默认分页大小</div>
                    </div>
                    <el-select v-model="prefs.pageSize" class="size-select" @change="save">
                        <el-option v-for="size in [10, 20, 50, 100]" :key="size" :label="size" :value="size" />
                    </el-select>
                </div>
                <div class="setting-row">
                    <div>
                        <div class="row-title">深色主题</div>
                        <div class="row-sub">与顶栏月亮/太阳按钮同步</div>
                    </div>
                    <el-switch
                        :model-value="prefs.theme === 'dark'"
                        @change="onThemeChange"
                    />
                </div>
                <div class="section-actions">
                    <el-button size="small" @click="reset">恢复默认</el-button>
                </div>
            </section>

            <section class="section">
                <h3 class="section-title">会话信息</h3>
                <el-descriptions :column="1" border class="session-desc">
                    <el-descriptions-item label="登录受众">{{ auth.audience }}</el-descriptions-item>
                    <el-descriptions-item label="登录状态">
                        <el-tag :type="auth.isAuthenticated ? 'success' : 'info'" size="small">
                            {{ auth.isAuthenticated ? '已登录' : '未登录' }}
                        </el-tag>
                    </el-descriptions-item>
                    <el-descriptions-item label="Access Token 过期时间">
                        {{ formatDateTime(auth.expiresAt) || '-' }}
                    </el-descriptions-item>
                </el-descriptions>
                <div class="section-actions">
                    <el-button size="small" @click="$router.push({ name: 'profile' })">
                        查看个人资料
                    </el-button>
                </div>
            </section>
        </el-card>
    </div>
</template>

<script>
import { ElMessage } from 'element-plus';
import { useAuthStore } from '@/stores/auth.js';
import { formatDateTime } from '@/utils/format.js';
import { preferences, savePreferences, resetPreferences } from '@/utils/preferences.js';

export default {
    name: 'SettingsView',
    data() {
        return {
            prefs: preferences,
            auth: useAuthStore(),
        };
    },
    methods: {
        formatDateTime,
        onThemeChange(value) {
            this.prefs.theme = value ? 'dark' : 'light';
            this.save();
        },
        save() {
            savePreferences();
            ElMessage.success('偏好已保存');
        },
        reset() {
            resetPreferences();
            ElMessage.success('已恢复默认设置');
        },
    },
};
</script>

<style scoped>
.settings-card {
    max-width: 760px;
}
.card-title {
    font-weight: 600;
}
.notice {
    margin-bottom: 20px;
}
.section + .section {
    margin-top: 24px;
    padding-top: 20px;
    border-top: 1px solid var(--app-border);
}
.section-title {
    margin: 0 0 14px;
    font-size: 14px;
    font-weight: 600;
    color: #303133;
}
.setting-row {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 16px;
    padding: 10px 0;
}
.row-title {
    font-size: 13px;
    color: #303133;
}
.row-sub {
    margin-top: 4px;
    font-size: 12px;
    color: #909399;
}
.size-select {
    width: 110px;
}
.section-actions {
    margin-top: 12px;
}
.session-desc {
    max-width: 560px;
    font-size: 13px;
}
</style>
