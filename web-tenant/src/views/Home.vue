<template>
    <div>
        <el-card>
            <template #header>
                <span>我的租户</span>
            </template>
            <p>当前账号：{{ auth.user?.display_name ?? '-' }}</p>
            <el-table :data="auth.tenants" row-key="id">
                <el-table-column prop="code" label="编码" />
                <el-table-column prop="name" label="名称" />
                <el-table-column prop="status" label="状态" />
                <el-table-column label="操作">
                    <template #default="{ row }">
                        <el-button size="small" @click="select(row.id)">进入</el-button>
                    </template>
                </el-table-column>
            </el-table>
            <el-alert
                v-if="auth.currentTenant"
                class="tenant-result"
                type="success"
                :closable="false"
                :title="`已验证成员身份：租户 ${auth.currentTenant.tenant_id}，成员 ${auth.currentTenant.member_id}，部门数 ${auth.currentTenant.department_count}`"
            />
        </el-card>
    </div>
</template>

<script>
import { ElMessage } from 'element-plus';
import { useAuthStore } from '@/stores/auth.js';

export default {
    name: 'TenantHome',
    data() {
        return { auth: useAuthStore() };
    },
    methods: {
        async select(tenantId) {
            try {
                await this.auth.selectTenant(tenantId);
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '成员身份校验失败');
            }
        },
    },
};
</script>

<style scoped>
.tenant-result {
    margin-top: 16px;
}
</style>
