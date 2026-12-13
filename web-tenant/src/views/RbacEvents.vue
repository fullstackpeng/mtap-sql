<template>
    <div class="events-page">
        <div class="page-head">
            <div>
                <h2>授权事件</h2>
                <p>记录角色创建、编辑、删除、权限变更和成员角色分配。</p>
            </div>
            <el-button @click="load">刷新</el-button>
        </div>

        <el-table :data="items" v-loading="loading" size="small">
            <el-table-column prop="event_type" label="事件" min-width="200" />
            <el-table-column label="目标" min-width="160">
                <template #default="{ row }">
                    {{ row.target_type || '-' }} {{ row.target_id || '' }}
                </template>
            </el-table-column>
            <el-table-column label="操作者成员" width="120">
                <template #default="{ row }">{{ row.actor_member_id || '-' }}</template>
            </el-table-column>
            <el-table-column label="时间" width="180">
                <template #default="{ row }">{{ formatDateTime(row.created_at) }}</template>
            </el-table-column>
            <el-table-column prop="reason" label="原因" min-width="140" show-overflow-tooltip />
        </el-table>

        <div class="pager">
            <el-pagination
                background
                layout="total, prev, pager, next"
                :total="total"
                :page-size="pageSize"
                :current-page="page"
                @current-change="onPage"
            />
        </div>
    </div>
</template>

<script>
import { ElMessage } from 'element-plus';
import { useAuthStore } from '@/stores/auth.js';
import { listRbacEvents } from '@/api/rbac.js';
import { formatDateTime } from '@/utils/format.js';
import { preferences } from '@/utils/preferences.js';

export default {
    name: 'TenantRbacEvents',
    data() {
        return {
            auth: useAuthStore(),
            items: [],
            total: 0,
            page: 1,
            pageSize: preferences.pageSize,
            loading: false,
        };
    },
    mounted() {
        this.load();
    },
    methods: {
        formatDateTime,
        tenantId() {
            return this.auth.currentTenant?.tenant_id ?? this.auth.tenants?.[0]?.id ?? null;
        },
        onPage(page) {
            this.page = page;
            this.load();
        },
        async load() {
            const tenantId = this.tenantId();
            if (!tenantId) {
                ElMessage.warning('尚未选择租户');
                return;
            }
            this.loading = true;
            try {
                const response = await listRbacEvents(tenantId, {
                    limit: this.pageSize,
                    offset: (this.page - 1) * this.pageSize,
                });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '事件加载失败');
                    return;
                }
                this.items = result.items ?? [];
                this.total = Number(result.total ?? 0);
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '事件加载失败');
            } finally {
                this.loading = false;
            }
        },
    },
};
</script>

<style scoped>
.events-page {
    display: flex;
    flex-direction: column;
    gap: 16px;
}
.page-head {
    display: flex;
    align-items: flex-start;
    justify-content: space-between;
}
.page-head h2 {
    margin: 0;
    font-size: 20px;
    color: #1f2d3d;
}
.page-head p {
    margin: 6px 0 0;
    font-size: 13px;
    color: #909399;
}
.pager {
    display: flex;
    justify-content: flex-end;
}
</style>
