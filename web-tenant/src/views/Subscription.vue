<template>
    <div class="subscription-page">
        <div class="page-head">
            <div>
                <h2>当前订阅</h2>
                <p>查看本租户已开通的产品订阅和有效周期。</p>
            </div>
            <el-button :loading="loading" @click="load">刷新</el-button>
        </div>

        <el-empty v-if="!loading && !subscriptions.length" description="当前租户暂无订阅" />

        <div v-else class="subscription-grid" v-loading="loading">
            <el-card v-for="item in subscriptions" :key="item.id" class="subscription-card">
                <div class="card-head">
                    <div>
                        <div class="product-name">{{ item.product_name }}</div>
                        <div class="product-code">{{ item.product_code }}</div>
                    </div>
                    <el-tag :type="effectiveType(item.effective_status)" size="small">
                        {{ effectiveText(item.effective_status) }}
                    </el-tag>
                </div>

                <div class="info-row">
                    <span class="label">当前周期</span>
                    <span v-if="item.current_period">
                        {{ item.current_period.plan_name }} · v{{ item.current_period.version_no }}
                    </span>
                    <span v-else>-</span>
                </div>
                <div class="info-row">
                    <span class="label">有效期</span>
                    <span v-if="item.current_period">
                        {{ formatDateTime(item.current_period.starts_at) }} ~
                        {{ formatDateTime(item.current_period.ends_at) }}
                    </span>
                    <span v-else>-</span>
                </div>
                <div class="info-row">
                    <span class="label">下一周期</span>
                    <span>{{ formatDateTime(item.next_period_start) || '-' }}</span>
                </div>
                <div class="info-row">
                    <span class="label">试用记录</span>
                    <span>{{ formatDateTime(item.trial_used_at) || '-' }}</span>
                </div>
            </el-card>
        </div>

        <div v-if="total > pageSize" class="pager">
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
import { listSubscriptions } from '@/api/subscription.js';
import { formatDateTime } from '@/utils/format.js';
import { preferences } from '@/utils/preferences.js';

const effectiveMap = {
    trialing: { text: '试用中', type: 'success' },
    active: { text: '生效中', type: 'success' },
    scheduled: { text: '待生效', type: 'info' },
    expired: { text: '已过期', type: 'warning' },
    suspended: { text: '已暂停', type: 'warning' },
    closed: { text: '已关闭', type: 'info' },
};

export default {
    name: 'TenantSubscription',
    data() {
        return {
            auth: useAuthStore(),
            subscriptions: [],
            loading: false,
            page: 1,
            pageSize: preferences.pageSize,
            total: 0,
        };
    },
    mounted() {
        this.load();
    },
    methods: {
        formatDateTime,
        effectiveText(status) {
            return effectiveMap[status]?.text ?? status;
        },
        effectiveType(status) {
            return effectiveMap[status]?.type ?? 'info';
        },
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
                const response = await listSubscriptions(tenantId, {
                    limit: this.pageSize,
                    offset: (this.page - 1) * this.pageSize,
                });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '订阅加载失败');
                    return;
                }
                this.subscriptions = result.subscriptions ?? [];
                this.total = Number(result.total ?? 0);
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '订阅加载失败');
            } finally {
                this.loading = false;
            }
        },
    },
};
</script>

<style scoped>
.subscription-page {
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
.subscription-grid {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(320px, 1fr));
    gap: 16px;
}
.subscription-card {
    border-radius: 10px;
}
.card-head {
    display: flex;
    align-items: flex-start;
    justify-content: space-between;
    margin-bottom: 16px;
}
.product-name {
    font-size: 16px;
    font-weight: 600;
    color: #1f2d3d;
}
.product-code {
    margin-top: 4px;
    font-size: 12px;
    color: #909399;
}
.info-row {
    display: flex;
    justify-content: space-between;
    gap: 12px;
    padding: 7px 0;
    border-top: 1px dashed #ebeef5;
    font-size: 13px;
    color: #606266;
}
.label {
    color: #909399;
}
.pager {
    display: flex;
    justify-content: flex-end;
}
</style>
