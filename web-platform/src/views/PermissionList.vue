<template>
    <div>
        <el-card>
            <template #header>
                <div class="card-header">
                    <span>权限目录</span>
                    <el-button size="small" @click="load">刷新</el-button>
                </div>
            </template>
            <el-alert
                class="notice"
                type="info"
                :closable="false"
                show-icon
                title="权限为代码契约，仅由数据库迁移维护；此页只读展示。"
            />
            <el-table :data="permissions" v-loading="loading" row-key="id">
                <el-table-column prop="code" label="编码" min-width="220" />
                <el-table-column prop="name" label="名称" min-width="150" />
                <el-table-column prop="module" label="模块" width="110" />
                <el-table-column label="风险" width="90">
                    <template #default="{ row }">
                        <el-tag :type="row.risk_level === 'high' ? 'danger' : 'info'" size="small">
                            {{ row.risk_level === 'high' ? '高风险' : '普通' }}
                        </el-tag>
                    </template>
                </el-table-column>
                <el-table-column label="可委派" width="90">
                    <template #default="{ row }">
                        <el-tag :type="row.is_delegable ? 'success' : 'info'" size="small">
                            {{ row.is_delegable ? '是' : '否' }}
                        </el-tag>
                    </template>
                </el-table-column>
                <el-table-column label="状态" width="90">
                    <template #default="{ row }">
                        <el-tag :type="row.is_enabled ? 'success' : 'info'" size="small">
                            {{ row.is_enabled ? '启用' : '停用' }}
                        </el-tag>
                    </template>
                </el-table-column>
                <template #empty>
                    <div class="empty-state">暂无权限</div>
                </template>
            </el-table>
        </el-card>
    </div>
</template>

<script>
import { ElMessage } from 'element-plus';
import { listPermissions } from '@/api/rbac.js';

export default {
    name: 'PermissionList',
    data() {
        return {
            permissions: [],
            loading: false,
        };
    },
    mounted() {
        this.load();
    },
    methods: {
        async load() {
            this.loading = true;
            try {
                const response = await listPermissions();
                const result = response.data.data;
                if (result.ok) this.permissions = result.permissions ?? [];
                else ElMessage.error(result.error ?? '加载失败');
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '加载失败');
            } finally {
                this.loading = false;
            }
        },
    },
};
</script>

<style scoped>
.card-header {
    display: flex;
    align-items: center;
    justify-content: space-between;
    font-weight: 600;
}
.notice {
    margin-bottom: 16px;
}
.empty-state {
    padding: 40px 0;
    color: #a8abb2;
    text-align: center;
}
</style>
