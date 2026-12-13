<template>
    <div class="entitlements-page">
        <div class="page-head">
            <div>
                <h2>权益与用量</h2>
                <p>查看本租户当前生效的功能、配额和已记录用量。</p>
            </div>
            <el-button :loading="loading" @click="load">刷新</el-button>
        </div>

        <el-empty v-if="!loading && !subscriptions.length" description="当前租户暂无订阅权益" />

        <div v-else v-loading="loading" class="section-list">
            <el-card v-for="item in subscriptions" :key="item.subscription.id" class="section-card">
                <div class="section-head">
                    <div>
                        <span class="product-name">{{ item.subscription.product_name }}</span>
                        <span class="plan-name" v-if="item.plan_version">
                            {{ item.plan_version.plan_name }} · v{{ item.plan_version.version_no }}
                        </span>
                    </div>
                    <el-tag :type="effectiveType(item.subscription.effective_status)" size="small">
                        {{ effectiveText(item.subscription.effective_status) }}
                    </el-tag>
                </div>

                <div class="sub-title">功能权益</div>
                <el-table :data="item.features" size="small">
                    <el-table-column prop="code" label="编码" min-width="150" />
                    <el-table-column prop="name" label="名称" min-width="160" />
                    <el-table-column label="结果" width="100">
                        <template #default="{ row }">
                            <el-tag :type="row.effective_enabled ? 'success' : 'info'" size="small">
                                {{ row.effective_enabled ? '启用' : '关闭' }}
                            </el-tag>
                        </template>
                    </el-table-column>
                </el-table>

                <div class="sub-title">资源配额</div>
                <el-table :data="item.quotas" size="small">
                    <el-table-column prop="code" label="编码" min-width="140" />
                    <el-table-column prop="name" label="名称" min-width="160" />
                    <el-table-column label="计量" width="110">
                        <template #default="{ row }">{{ meterText(row.meter_type) }}</template>
                    </el-table-column>
                    <el-table-column label="上限" width="110">
                        <template #default="{ row }">
                            {{ row.effective_is_unlimited ? '无限' : (row.effective_limit_value ?? '0') }}
                        </template>
                    </el-table-column>
                    <el-table-column label="已用量" width="110">
                        <template #default="{ row }">{{ row.used_value }}</template>
                    </el-table-column>
                </el-table>
            </el-card>
        </div>

        <el-card class="section-card">
            <div class="section-head">
                <span class="product-name">用量明细</span>
            </div>
            <el-table :data="usage" size="small">
                <el-table-column prop="product_name" label="产品" min-width="150" />
                <el-table-column prop="quota_name" label="配额" min-width="140" />
                <el-table-column prop="quota_code" label="编码" min-width="130" />
                <el-table-column label="计量" width="110">
                    <template #default="{ row }">{{ meterText(row.meter_type) }}</template>
                </el-table-column>
                <el-table-column prop="bucket_start" label="计量桶" width="120" />
                <el-table-column prop="used_value" label="已用量" width="110" />
            </el-table>
        </el-card>
    </div>
</template>

<script>
import { ElMessage } from 'element-plus';
import { useAuthStore } from '@/stores/auth.js';
import { getEntitlements, getQuotaUsage } from '@/api/subscription.js';

const effectiveMap = {
    trialing: { text: '试用中', type: 'success' },
    active: { text: '生效中', type: 'success' },
    scheduled: { text: '待生效', type: 'info' },
    expired: { text: '已过期', type: 'warning' },
    suspended: { text: '已暂停', type: 'warning' },
    closed: { text: '已关闭', type: 'info' },
};

export default {
    name: 'TenantEntitlements',
    data() {
        return {
            auth: useAuthStore(),
            subscriptions: [],
            usage: [],
            loading: false,
        };
    },
    mounted() {
        this.load();
    },
    methods: {
        effectiveText(status) {
            return effectiveMap[status]?.text ?? status;
        },
        effectiveType(status) {
            return effectiveMap[status]?.type ?? 'info';
        },
        meterText(value) {
            return { gauge: '当前占用', monthly_counter: '自然月累计' }[value] ?? value;
        },
        tenantId() {
            return this.auth.currentTenant?.tenant_id ?? this.auth.tenants?.[0]?.id ?? null;
        },
        async load() {
            const tenantId = this.tenantId();
            if (!tenantId) {
                ElMessage.warning('尚未选择租户');
                return;
            }
            this.loading = true;
            try {
                const [entitlementsResponse, usageResponse] = await Promise.all([
                    getEntitlements(tenantId),
                    getQuotaUsage(tenantId),
                ]);
                const entitlements = entitlementsResponse.data.data;
                const usage = usageResponse.data.data;
                if (!entitlements.ok) {
                    ElMessage.error(entitlements.error ?? '权益加载失败');
                    return;
                }
                if (!usage.ok) {
                    ElMessage.error(usage.error ?? '用量加载失败');
                    return;
                }
                this.subscriptions = entitlements.subscriptions ?? [];
                this.usage = usage.items ?? [];
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '权益加载失败');
            } finally {
                this.loading = false;
            }
        },
    },
};
</script>

<style scoped>
.entitlements-page {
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
.section-list {
    display: flex;
    flex-direction: column;
    gap: 16px;
}
.section-card {
    border-radius: 10px;
}
.section-head {
    display: flex;
    align-items: center;
    justify-content: space-between;
    margin-bottom: 8px;
}
.product-name {
    font-size: 16px;
    font-weight: 600;
    color: #1f2d3d;
}
.plan-name {
    margin-left: 10px;
    font-size: 12px;
    color: #909399;
}
.sub-title {
    margin: 18px 0 8px;
    font-size: 14px;
    font-weight: 600;
    color: #303133;
}
</style>
