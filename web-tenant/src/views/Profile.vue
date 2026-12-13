<template>
    <div class="profile-page">
        <el-card class="profile-card">
            <template #header>
                <div class="card-title">个人资料</div>
            </template>

            <div class="profile-head">
                <el-avatar :size="64" class="profile-avatar">{{ initial }}</el-avatar>
                <div>
                    <div class="display-name">{{ auth.user?.display_name ?? '租户用户' }}</div>
                    <div class="sub">租户端账号 · 资料只读，修改接口尚未开放</div>
                </div>
            </div>

            <el-descriptions :column="1" border class="profile-desc">
                <el-descriptions-item label="显示名称">
                    {{ auth.user?.display_name ?? '-' }}
                </el-descriptions-item>
                <el-descriptions-item label="登录受众">{{ auth.audience }}</el-descriptions-item>
                <el-descriptions-item label="当前租户">
                    {{ currentTenantName }}
                </el-descriptions-item>
                <el-descriptions-item label="成员 ID">
                    {{ auth.currentTenant?.member_id ?? '-' }}
                </el-descriptions-item>
                <el-descriptions-item label="登录状态">
                    <el-tag :type="auth.isAuthenticated ? 'success' : 'info'" size="small">
                        {{ auth.isAuthenticated ? '已登录' : '未登录' }}
                    </el-tag>
                </el-descriptions-item>
                <el-descriptions-item label="Access Token 过期时间">
                    {{ formatDateTime(auth.expiresAt) || '-' }}
                </el-descriptions-item>
            </el-descriptions>

            <div class="actions">
                <el-button type="primary" :loading="loading" @click="refreshProfile">
                    刷新资料
                </el-button>
                <el-button @click="$router.push({ name: 'settings' })">偏好设置</el-button>
            </div>
        </el-card>
    </div>
</template>

<script>
import { ElMessage } from 'element-plus';
import { useAuthStore } from '@/stores/auth.js';
import { formatDateTime } from '@/utils/format.js';

export default {
    name: 'TenantProfileView',
    data() {
        return {
            auth: useAuthStore(),
            loading: false,
        };
    },
    computed: {
        initial() {
            return (this.auth.user?.display_name ?? 'T').slice(0, 1);
        },
        currentTenantName() {
            const tenantId = this.auth.currentTenant?.tenant_id;
            return this.auth.tenants?.find((tenant) => tenant.id === tenantId)?.name ?? '-';
        },
    },
    methods: {
        formatDateTime,
        async refreshProfile() {
            this.loading = true;
            try {
                await this.auth.fetchMe();
                ElMessage.success('资料已更新');
            } catch {
                ElMessage.error('资料刷新失败，请重新登录');
            } finally {
                this.loading = false;
            }
        },
    },
};
</script>

<style scoped>
.profile-card {
    max-width: 720px;
}
.card-title {
    font-weight: 600;
}
.profile-head {
    display: flex;
    align-items: center;
    gap: 16px;
    padding-bottom: 20px;
}
.profile-avatar {
    background: linear-gradient(135deg, #409eff, #7b5cff);
    color: #ffffff;
    font-size: 24px;
}
.display-name {
    font-size: 18px;
    font-weight: 600;
    color: #1f2d3d;
}
.sub {
    margin-top: 6px;
    font-size: 12px;
    color: #909399;
}
.profile-desc {
    max-width: 560px;
}
.actions {
    display: flex;
    gap: 8px;
    margin-top: 20px;
}
</style>
