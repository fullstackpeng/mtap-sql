<template>
    <div class="entitlements-page">
        <div class="page-head">
            <div>
                <h2 class="page-title">权益调整</h2>
                <p class="page-description">覆盖是绝对值替换；覆盖仅在订阅有效时生效，最长 90 天。配额对账只针对 gauge 配额。</p>
            </div>
            <div class="page-actions">
                <el-select v-model="tenantId" filterable placeholder="选择租户" class="tenant-select" @change="onTenantChange">
                    <el-option
                        v-for="tenant in tenants"
                        :key="tenant.id"
                        :label="`${tenant.name}（${tenant.code}）`"
                        :value="tenant.id"
                    />
                </el-select>
                <el-select v-model="subscriptionId" placeholder="选择订阅" class="subscription-select" @change="loadEntitlements">
                    <el-option
                        v-for="subscription in subscriptions"
                        :key="subscription.id"
                        :label="`${subscription.product_name} · ${effectiveText(subscription.effective_status)}`"
                        :value="subscription.id"
                    />
                </el-select>
                <el-button @click="loadEntitlements">刷新</el-button>
            </div>
        </div>

        <el-empty v-if="!subscriptions.length && !loading" description="该租户暂无订阅" />

        <template v-else>
            <el-card v-loading="loading">
                <template v-if="data">
                    <div class="summary-row">
                        <div>
                            <span class="summary-name">{{ data.subscription.product_name }}</span>
                            <span class="summary-code">{{ data.plan_version ? `${data.plan_version.plan_name} · v${data.plan_version.version_no}` : '无当前周期' }}</span>
                        </div>
                        <el-tag :type="effectiveType(data.subscription.effective_status)" size="small">
                            {{ effectiveText(data.subscription.effective_status) }}
                        </el-tag>
                    </div>

                    <el-tabs v-model="activeTab">
                        <el-tab-pane label="功能权益" name="features">
                            <el-table :data="data.features" size="small">
                                <el-table-column prop="code" label="编码" min-width="140" />
                                <el-table-column prop="name" label="名称" min-width="150" />
                                <el-table-column label="套餐" width="90">
                                    <template #default="{ row }">{{ row.plan_enabled ? '包含' : '不包含' }}</template>
                                </el-table-column>
                                <el-table-column label="覆盖" width="90">
                                    <template #default="{ row }">
                                        <span v-if="row.override_enabled === null">-</span>
                                        <span v-else>{{ row.override_enabled ? '启用' : '关闭' }}</span>
                                    </template>
                                </el-table-column>
                                <el-table-column label="最终结果" width="100">
                                    <template #default="{ row }">
                                        <el-tag :type="row.effective_enabled ? 'success' : 'info'" size="small">
                                            {{ row.effective_enabled ? '启用' : '关闭' }}
                                        </el-tag>
                                    </template>
                                </el-table-column>
                                <el-table-column label="来源" width="90">
                                    <template #default="{ row }">{{ sourceText(row.source) }}</template>
                                </el-table-column>
                                <el-table-column label="操作" width="100" fixed="right">
                                    <template #default="{ row }">
                                        <el-button
                                            v-permission="'platform:subscription:override'"
                                            link
                                            type="primary"
                                            @click="openFeatureOverride(row)"
                                        >
                                            覆盖
                                        </el-button>
                                    </template>
                                </el-table-column>
                            </el-table>
                        </el-tab-pane>

                        <el-tab-pane label="资源配额" name="quotas">
                            <el-table :data="data.quotas" size="small">
                                <el-table-column prop="code" label="编码" min-width="130" />
                                <el-table-column prop="name" label="名称" min-width="150" />
                                <el-table-column label="计量" width="100">
                                    <template #default="{ row }">{{ meterText(row.meter_type) }}</template>
                                </el-table-column>
                                <el-table-column label="套餐上限" width="110">
                                    <template #default="{ row }">
                                        {{ row.plan_is_unlimited ? '无限' : (row.plan_limit_value ?? '0') }}
                                    </template>
                                </el-table-column>
                                <el-table-column label="最终上限" width="110">
                                    <template #default="{ row }">
                                        {{ row.effective_is_unlimited ? '无限' : (row.effective_limit_value ?? '0') }}
                                    </template>
                                </el-table-column>
                                <el-table-column label="已用量" width="100">
                                    <template #default="{ row }">{{ row.used_value }}</template>
                                </el-table-column>
                                <el-table-column label="来源" width="90">
                                    <template #default="{ row }">{{ sourceText(row.source) }}</template>
                                </el-table-column>
                                <el-table-column label="操作" width="160" fixed="right">
                                    <template #default="{ row }">
                                        <el-button
                                            v-permission="'platform:subscription:override'"
                                            link
                                            type="primary"
                                            @click="openQuotaOverride(row)"
                                        >
                                            覆盖
                                        </el-button>
                                        <el-button
                                            v-if="row.meter_type === 'gauge'"
                                            v-permission="'platform:subscription:reconcile'"
                                            link
                                            type="warning"
                                            @click="openReconcile(row)"
                                        >
                                            对账
                                        </el-button>
                                    </template>
                                </el-table-column>
                            </el-table>
                        </el-tab-pane>

                        <el-tab-pane label="覆盖记录" name="overrides">
                            <el-table :data="data.overrides" size="small">
                                <el-table-column label="类型" width="90">
                                    <template #default="{ row }">{{ row.kind === 'feature' ? '功能' : '配额' }}</template>
                                </el-table-column>
                                <el-table-column prop="code" label="编码" min-width="130" />
                                <el-table-column prop="name" label="名称" min-width="140" />
                                <el-table-column label="覆盖值" width="120">
                                    <template #default="{ row }">
                                        <template v-if="row.kind === 'feature'">{{ row.is_enabled ? '启用' : '关闭' }}</template>
                                        <template v-else>{{ row.is_unlimited ? '无限' : row.limit_value }}</template>
                                    </template>
                                </el-table-column>
                                <el-table-column label="有效期" min-width="280">
                                    <template #default="{ row }">
                                        {{ formatDateTime(row.starts_at) }} ~ {{ formatDateTime(row.ends_at) }}
                                    </template>
                                </el-table-column>
                                <el-table-column label="状态" width="90">
                                    <template #default="{ row }">
                                        <el-tag :type="row.revoked_at ? 'info' : 'success'" size="small">
                                            {{ row.revoked_at ? '已撤销' : '生效中' }}
                                        </el-tag>
                                    </template>
                                </el-table-column>
                                <el-table-column prop="reason" label="原因" min-width="140" show-overflow-tooltip />
                                <el-table-column label="操作" width="90" fixed="right">
                                    <template #default="{ row }">
                                        <el-button
                                            v-if="!row.revoked_at"
                                            v-permission="'platform:subscription:override'"
                                            link
                                            type="danger"
                                            @click="revokeOverride(row)"
                                        >
                                            撤销
                                        </el-button>
                                    </template>
                                </el-table-column>
                            </el-table>
                        </el-tab-pane>
                    </el-tabs>
                </template>
            </el-card>
        </template>

        <el-dialog v-model="overrideVisible" :title="overrideForm.kind === 'feature' ? '功能覆盖' : '配额覆盖'" width="520px">
            <el-form :model="overrideForm" label-width="90px">
                <el-form-item label="目标" required>
                    <el-input :model-value="overrideTargetLabel" disabled />
                </el-form-item>
                <el-form-item v-if="overrideForm.kind === 'feature'" label="覆盖为">
                    <el-switch v-model="overrideForm.is_enabled" active-text="启用" inactive-text="关闭" />
                </el-form-item>
                <template v-else>
                    <el-form-item label="无限额度">
                        <el-switch v-model="overrideForm.is_unlimited" />
                    </el-form-item>
                    <el-form-item v-if="!overrideForm.is_unlimited" label="额度" required>
                        <el-input v-model="overrideForm.limit_value" placeholder="非负整数" />
                    </el-form-item>
                </template>
                <el-form-item label="开始时间" required>
                    <el-date-picker v-model="overrideForm.starts_at" type="datetime" class="form-select" />
                </el-form-item>
                <el-form-item label="结束时间" required>
                    <el-date-picker v-model="overrideForm.ends_at" type="datetime" class="form-select" />
                </el-form-item>
                <el-form-item label="原因" required>
                    <el-input v-model="overrideForm.reason" type="textarea" :rows="2" maxlength="300" />
                </el-form-item>
            </el-form>
            <template #footer>
                <el-button @click="overrideVisible = false">取消</el-button>
                <el-button type="primary" :loading="saving" @click="submitOverride">保存</el-button>
            </template>
        </el-dialog>

        <el-dialog v-model="reconcileVisible" title="配额对账" width="480px">
            <el-form :model="reconcileForm" label-width="90px">
                <el-form-item label="配额" required>
                    <el-input :model-value="reconcileTargetLabel" disabled />
                </el-form-item>
                <el-form-item label="实际用量" required>
                    <el-input v-model="reconcileForm.used_value" placeholder="非负整数" />
                </el-form-item>
                <el-form-item label="原因" required>
                    <el-input v-model="reconcileForm.reason" type="textarea" :rows="2" maxlength="300" />
                </el-form-item>
            </el-form>
            <template #footer>
                <el-button @click="reconcileVisible = false">取消</el-button>
                <el-button type="primary" :loading="saving" @click="submitReconcile">保存</el-button>
            </template>
        </el-dialog>
    </div>
</template>

<script>
import { ElMessage, ElMessageBox } from 'element-plus';
import { listTenants } from '@/api/platform.js';
import {
    createEntitlementOverride,
    getSubscriptionEntitlements,
    listTenantSubscriptions,
    reconcileQuotaUsage,
    revokeEntitlementOverride,
} from '@/api/billing.js';
import { formatDateTime } from '@/utils/format.js';

const effectiveMap = {
    trialing: { text: '试用中', type: 'success' },
    active: { text: '生效中', type: 'success' },
    scheduled: { text: '待生效', type: 'info' },
    expired: { text: '已过期', type: 'warning' },
    suspended: { text: '已暂停', type: 'warning' },
    closed: { text: '已关闭', type: 'info' },
};

export default {
    name: 'EntitlementsView',
    data() {
        return {
            tenants: [],
            tenantId: '',
            subscriptions: [],
            subscriptionId: '',
            data: null,
            activeTab: 'features',
            loading: false,
            saving: false,
            overrideVisible: false,
            overrideTarget: null,
            overrideForm: {
                kind: 'feature',
                target_id: '',
                is_enabled: true,
                limit_value: '0',
                is_unlimited: false,
                starts_at: new Date(),
                ends_at: new Date(Date.now() + 30 * 86400000),
                reason: '',
            },
            reconcileVisible: false,
            reconcileTarget: null,
            reconcileForm: { quota_id: '', used_value: '0', reason: '' },
        };
    },
    computed: {
        overrideTargetLabel() {
            return this.overrideTarget ? `${this.overrideTarget.name}（${this.overrideTarget.code}）` : '-';
        },
        reconcileTargetLabel() {
            return this.reconcileTarget ? `${this.reconcileTarget.name}（${this.reconcileTarget.code}）` : '-';
        },
    },
    mounted() {
        this.loadTenants();
    },
    methods: {
        formatDateTime,
        effectiveText(status) {
            return effectiveMap[status]?.text ?? status;
        },
        effectiveType(status) {
            return effectiveMap[status]?.type ?? 'info';
        },
        sourceText(source) {
            return { override: '覆盖', plan: '套餐', default: '默认' }[source] ?? source;
        },
        meterText(value) {
            return { gauge: '当前占用', monthly_counter: '自然月累计' }[value] ?? value;
        },
        toIso(value) {
            return value ? new Date(value).toISOString() : null;
        },
        newKey() {
            return crypto.randomUUID();
        },
        async loadTenants() {
            try {
                const response = await listTenants({ limit: 100, offset: 0 });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '租户加载失败');
                    return;
                }
                this.tenants = result.items ?? [];
                this.tenantId = this.tenants[0]?.id ?? '';
                await this.loadSubscriptions();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '租户加载失败');
            }
        },
        async onTenantChange() {
            this.subscriptionId = '';
            this.data = null;
            await this.loadSubscriptions();
        },
        async loadSubscriptions() {
            if (!this.tenantId) return;
            try {
                const response = await listTenantSubscriptions(this.tenantId, { limit: 100, offset: 0 });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '订阅加载失败');
                    return;
                }
                this.subscriptions = result.items ?? [];
                this.subscriptionId = this.subscriptions[0]?.id ?? '';
                await this.loadEntitlements();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '订阅加载失败');
            }
        },
        async loadEntitlements() {
            if (!this.subscriptionId) {
                this.data = null;
                return;
            }
            this.loading = true;
            try {
                const response = await getSubscriptionEntitlements(this.subscriptionId);
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '权益加载失败');
                    return;
                }
                this.data = result;
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '权益加载失败');
            } finally {
                this.loading = false;
            }
        },
        openFeatureOverride(row) {
            this.overrideTarget = row;
            this.overrideForm = {
                kind: 'feature',
                target_id: row.feature_id,
                is_enabled: !row.effective_enabled,
                limit_value: '0',
                is_unlimited: false,
                starts_at: new Date(),
                ends_at: new Date(Date.now() + 30 * 86400000),
                reason: '',
            };
            this.overrideVisible = true;
        },
        openQuotaOverride(row) {
            this.overrideTarget = row;
            this.overrideForm = {
                kind: 'quota',
                target_id: row.quota_id,
                is_enabled: true,
                limit_value: row.effective_limit_value ?? '0',
                is_unlimited: row.effective_is_unlimited,
                starts_at: new Date(),
                ends_at: new Date(Date.now() + 30 * 86400000),
                reason: '',
            };
            this.overrideVisible = true;
        },
        async submitOverride() {
            if (!this.overrideForm.reason.trim()) {
                ElMessage.warning('请填写原因');
                return;
            }
            const startsAt = this.toIso(this.overrideForm.starts_at);
            const endsAt = this.toIso(this.overrideForm.ends_at);
            if (!startsAt || !endsAt || Date.parse(endsAt) <= Date.parse(startsAt)) {
                ElMessage.warning('结束时间必须晚于开始时间');
                return;
            }
            this.saving = true;
            try {
                const payload = {
                    kind: this.overrideForm.kind,
                    target_id: this.overrideForm.target_id,
                    starts_at: startsAt,
                    ends_at: endsAt,
                    reason: this.overrideForm.reason,
                    idempotency_key: this.newKey(),
                };
                if (this.overrideForm.kind === 'feature') {
                    payload.is_enabled = this.overrideForm.is_enabled;
                } else {
                    payload.is_unlimited = this.overrideForm.is_unlimited;
                    payload.limit_value = this.overrideForm.is_unlimited
                        ? null
                        : String(this.overrideForm.limit_value || '0');
                }
                const response = await createEntitlementOverride(this.subscriptionId, payload);
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '覆盖保存失败');
                    return;
                }
                ElMessage.success('覆盖已保存');
                this.overrideVisible = false;
                await this.loadEntitlements();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '覆盖保存失败');
            } finally {
                this.saving = false;
            }
        },
        async revokeOverride(row) {
            try {
                await ElMessageBox.confirm(`确定撤销「${row.name}」的覆盖吗？`, '提示', { type: 'warning' });
            } catch {
                return;
            }
            try {
                const response = await revokeEntitlementOverride(
                    this.subscriptionId,
                    row.kind,
                    row.id,
                    { idempotency_key: this.newKey(), reason: '平台撤销' },
                );
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '撤销失败');
                    return;
                }
                ElMessage.success('覆盖已撤销');
                await this.loadEntitlements();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '撤销失败');
            }
        },
        openReconcile(row) {
            this.reconcileTarget = row;
            this.reconcileForm = {
                quota_id: row.quota_id,
                used_value: row.used_value ?? '0',
                reason: '',
            };
            this.reconcileVisible = true;
        },
        async submitReconcile() {
            if (!this.reconcileForm.reason.trim()) {
                ElMessage.warning('请填写原因');
                return;
            }
            this.saving = true;
            try {
                const response = await reconcileQuotaUsage(this.subscriptionId, {
                    quota_id: this.reconcileForm.quota_id,
                    used_value: String(this.reconcileForm.used_value || '0'),
                    reason: this.reconcileForm.reason,
                    idempotency_key: this.newKey(),
                });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '对账失败');
                    return;
                }
                ElMessage.success('对账已保存');
                this.reconcileVisible = false;
                await this.loadEntitlements();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '对账失败');
            } finally {
                this.saving = false;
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
.page-title {
    margin: 0;
    font-size: 20px;
    color: #1f2d3d;
}
.page-description {
    margin: 6px 0 0;
    font-size: 13px;
    color: #909399;
}
.page-actions {
    display: flex;
    gap: 8px;
    align-items: center;
}
.tenant-select {
    width: 230px;
}
.subscription-select {
    width: 230px;
}
.summary-row {
    display: flex;
    align-items: center;
    justify-content: space-between;
    margin-bottom: 8px;
}
.summary-name {
    font-size: 16px;
    font-weight: 600;
    margin-right: 10px;
}
.summary-code {
    color: #909399;
    font-size: 12px;
}
.form-select {
    width: 100%;
}
</style>
