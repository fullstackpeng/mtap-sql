<template>
    <div>
        <DataTablePage
            ref="page"
            title="订阅管理"
            description="按租户维护产品订阅；开通、续期、换套餐、暂停/恢复/关闭均记录订阅事件。"
            :items="items"
            :loading="loading"
            v-model:selected="selected"
            :total="total"
            :page="page"
            :page-size="pageSize"
            @search="search"
            @reset="reset"
            @refresh="load"
            @update:page="onPage"
            @update:pageSize="onSize"
        >
            <template #toolbar>
                <el-select
                    v-model="tenantId"
                    filterable
                    placeholder="选择租户"
                    class="tenant-select"
                    @change="onTenantChange"
                >
                    <el-option
                        v-for="tenant in tenants"
                        :key="tenant.id"
                        :label="`${tenant.name}（${tenant.code}）`"
                        :value="tenant.id"
                    />
                </el-select>
                <el-button
                    v-permission="'platform:subscription:create'"
                    type="primary"
                    :disabled="!tenantId"
                    @click="openCreate"
                >
                    开通订阅
                </el-button>
            </template>

            <template #filters>
                <el-select v-model="filters.status" placeholder="订阅状态" clearable class="filter-select" @change="search">
                    <el-option label="开通" value="open" />
                    <el-option label="已暂停" value="suspended" />
                    <el-option label="已关闭" value="closed" />
                </el-select>
            </template>

            <el-table-column prop="product_name" label="产品" min-width="150" />
            <el-table-column label="订阅状态" width="110">
                <template #default="{ row }">
                    <el-tag :type="containerStatusType(row.status)" size="small">
                        {{ containerStatusText(row.status) }}
                    </el-tag>
                </template>
            </el-table-column>
            <el-table-column label="当前状态" width="110">
                <template #default="{ row }">
                    <el-tag :type="effectiveStatusType(row.effective_status)" size="small">
                        {{ effectiveStatusText(row.effective_status) }}
                    </el-tag>
                </template>
            </el-table-column>
            <el-table-column label="当前周期" min-width="240">
                <template #default="{ row }">
                    <template v-if="row.current_period">
                        <div>{{ row.current_period.plan_name }} · v{{ row.current_period.version_no }}</div>
                        <div class="period-range">
                            {{ formatDateTime(row.current_period.starts_at) }} ~
                            {{ formatDateTime(row.current_period.ends_at) }}
                        </div>
                    </template>
                    <span v-else class="muted">无生效周期</span>
                </template>
            </el-table-column>
            <el-table-column label="下一周期" width="180">
                <template #default="{ row }">{{ formatDateTime(row.next_period_start) || '-' }}</template>
            </el-table-column>
            <el-table-column label="试用记录" width="170">
                <template #default="{ row }">{{ formatDateTime(row.trial_used_at) || '-' }}</template>
            </el-table-column>
            <el-table-column label="操作" fixed="right" width="360">
                <template #default="{ row }">
                    <el-button link type="primary" @click="openDetail(row)">详情</el-button>
                    <el-button
                        v-if="row.status !== 'closed'"
                        v-permission="'platform:subscription:renew'"
                        link
                        type="primary"
                        @click="openRenew(row)"
                    >
                        续期
                    </el-button>
                    <el-button
                        v-if="row.status !== 'closed'"
                        v-permission="'platform:subscription:change'"
                        link
                        type="primary"
                        @click="openChange(row)"
                    >
                        换套餐
                    </el-button>
                    <el-button
                        v-if="row.status === 'open'"
                        v-permission="'platform:subscription:suspend'"
                        link
                        type="warning"
                        @click="runAction(row, 'suspend', '暂停')"
                    >
                        暂停
                    </el-button>
                    <el-button
                        v-if="row.status === 'suspended'"
                        v-permission="'platform:subscription:resume'"
                        link
                        type="success"
                        @click="runAction(row, 'resume', '恢复')"
                    >
                        恢复
                    </el-button>
                    <el-button
                        v-if="row.status !== 'closed'"
                        v-permission="'platform:subscription:close'"
                        link
                        type="danger"
                        @click="runAction(row, 'close', '关闭')"
                    >
                        关闭
                    </el-button>
                </template>
            </el-table-column>
        </DataTablePage>

        <el-dialog v-model="createVisible" title="开通订阅" width="540px">
            <el-form :model="createForm" label-width="92px" v-loading="optionsLoading">
                <el-form-item label="产品" required>
                    <el-select v-model="createForm.product_id" filterable class="form-select" @change="onCreateProductChange">
                        <el-option
                            v-for="product in products"
                            :key="product.id"
                            :label="`${product.name}（${product.code}）`"
                            :value="product.id"
                        />
                    </el-select>
                </el-form-item>
                <el-form-item label="套餐版本" required>
                    <el-select v-model="createForm.plan_version_id" filterable class="form-select" placeholder="选择已发布版本">
                        <el-option
                            v-for="version in versionOptions"
                            :key="version.id"
                            :label="versionLabel(version)"
                            :value="version.id"
                        />
                    </el-select>
                </el-form-item>
                <el-form-item label="周期类型" required>
                    <el-radio-group v-model="createForm.period_type">
                        <el-radio value="standard">标准周期</el-radio>
                        <el-radio value="trial">免费试用</el-radio>
                    </el-radio-group>
                </el-form-item>
                <el-form-item label="原因">
                    <el-input v-model="createForm.reason" type="textarea" :rows="2" maxlength="300" />
                </el-form-item>
            </el-form>
            <template #footer>
                <el-button @click="createVisible = false">取消</el-button>
                <el-button type="primary" :loading="saving" @click="submitCreate">开通</el-button>
            </template>
        </el-dialog>

        <el-dialog v-model="renewVisible" title="续期订阅" width="520px">
            <el-form :model="renewForm" label-width="92px" v-loading="optionsLoading">
                <el-form-item label="套餐版本" required>
                    <el-select v-model="renewForm.plan_version_id" filterable class="form-select">
                        <el-option
                            v-for="version in versionOptions"
                            :key="version.id"
                            :label="versionLabel(version)"
                            :value="version.id"
                        />
                    </el-select>
                </el-form-item>
                <el-form-item label="原因">
                    <el-input v-model="renewForm.reason" type="textarea" :rows="2" maxlength="300" />
                </el-form-item>
            </el-form>
            <template #footer>
                <el-button @click="renewVisible = false">取消</el-button>
                <el-button type="primary" :loading="saving" @click="submitRenew">续期</el-button>
            </template>
        </el-dialog>

        <el-dialog v-model="changeVisible" title="变更订阅套餐" width="540px">
            <el-form :model="changeForm" label-width="100px" v-loading="optionsLoading">
                <el-form-item label="目标套餐版本" required>
                    <el-select v-model="changeForm.plan_version_id" filterable class="form-select">
                        <el-option
                            v-for="version in versionOptions"
                            :key="version.id"
                            :label="versionLabel(version)"
                            :value="version.id"
                        />
                    </el-select>
                </el-form-item>
                <el-form-item label="立即生效">
                    <el-switch v-model="changeForm.immediate" />
                    <div class="form-hint">关闭时从当前排期结束或当前时间开始；立即生效会截断当前周期。</div>
                </el-form-item>
                <el-form-item label="原因">
                    <el-input v-model="changeForm.reason" type="textarea" :rows="2" maxlength="300" />
                </el-form-item>
            </el-form>
            <template #footer>
                <el-button @click="changeVisible = false">取消</el-button>
                <el-button type="primary" :loading="saving" @click="submitChange">变更</el-button>
            </template>
        </el-dialog>

        <el-drawer v-model="detailVisible" title="订阅详情" size="720px">
            <div v-loading="detailLoading">
                <template v-if="detail">
                    <el-descriptions :column="2" border size="small">
                        <el-descriptions-item label="产品">{{ detail.subscription.product_name }}</el-descriptions-item>
                        <el-descriptions-item label="订阅状态">{{ containerStatusText(detail.subscription.status) }}</el-descriptions-item>
                        <el-descriptions-item label="当前状态">{{ effectiveStatusText(detail.subscription.effective_status) }}</el-descriptions-item>
                        <el-descriptions-item label="试用记录">{{ formatDateTime(detail.subscription.trial_used_at) || '-' }}</el-descriptions-item>
                        <el-descriptions-item label="创建时间">{{ formatDateTime(detail.subscription.created_at) }}</el-descriptions-item>
                        <el-descriptions-item label="版本">{{ detail.subscription.version }}</el-descriptions-item>
                    </el-descriptions>

                    <div class="section-title">订阅周期</div>
                    <el-table :data="detail.periods" size="small">
                        <el-table-column label="套餐" min-width="150">
                            <template #default="{ row }">{{ row.plan_name }} · v{{ row.version_no }}</template>
                        </el-table-column>
                        <el-table-column label="类型" width="90">
                            <template #default="{ row }">{{ row.period_type === 'trial' ? '试用' : '标准' }}</template>
                        </el-table-column>
                        <el-table-column label="状态" width="90">
                            <template #default="{ row }">
                                <el-tag :type="row.status === 'valid' ? 'success' : 'info'" size="small">
                                    {{ row.status === 'valid' ? '有效' : '已取消' }}
                                </el-tag>
                            </template>
                        </el-table-column>
                        <el-table-column label="开始" width="160">
                            <template #default="{ row }">{{ formatDateTime(row.starts_at) }}</template>
                        </el-table-column>
                        <el-table-column label="结束" width="160">
                            <template #default="{ row }">{{ formatDateTime(row.ends_at) }}</template>
                        </el-table-column>
                        <el-table-column label="金额" width="120">
                            <template #default="{ row }">{{ row.currency }} {{ row.quoted_amount }}</template>
                        </el-table-column>
                        <el-table-column label="操作" width="90">
                            <template #default="{ row }">
                                <el-button
                                    v-if="row.status === 'valid' && isFuture(row)"
                                    v-permission="'platform:subscription:change'"
                                    link
                                    type="danger"
                                    @click="cancelPeriod(row)"
                                >
                                    取消
                                </el-button>
                            </template>
                        </el-table-column>
                    </el-table>

                    <div class="section-title">订阅事件</div>
                    <el-table :data="detail.events" size="small">
                        <el-table-column prop="event_type" label="事件" min-width="210" />
                        <el-table-column label="时间" width="180">
                            <template #default="{ row }">{{ formatDateTime(row.created_at) }}</template>
                        </el-table-column>
                        <el-table-column prop="reason" label="原因" min-width="140" show-overflow-tooltip />
                    </el-table>
                </template>
            </div>
        </el-drawer>
    </div>
</template>

<script>
import { ElMessage, ElMessageBox } from 'element-plus';
import DataTablePage from '@/components/DataTablePage.vue';
import { listTenants } from '@/api/platform.js';
import { listPlans, listPlanVersions, listProducts } from '@/api/product.js';
import {
    cancelSubscriptionPeriod,
    changeSubscriptionPlan,
    createSubscription,
    getSubscription,
    listTenantSubscriptions,
    renewSubscription,
    subscriptionAction,
} from '@/api/billing.js';
import { formatDateTime } from '@/utils/format.js';
import { preferences } from '@/utils/preferences.js';

const containerStatusMap = {
    open: { text: '开通', type: 'success' },
    suspended: { text: '已暂停', type: 'warning' },
    closed: { text: '已关闭', type: 'info' },
};

const effectiveStatusMap = {
    trialing: { text: '试用中', type: 'success' },
    active: { text: '生效中', type: 'success' },
    scheduled: { text: '待生效', type: 'info' },
    expired: { text: '已过期', type: 'warning' },
    suspended: { text: '已暂停', type: 'warning' },
    closed: { text: '已关闭', type: 'info' },
};

export default {
    name: 'SubscriptionList',
    components: { DataTablePage },
    data() {
        return {
            tenants: [],
            products: [],
            tenantId: '',
            items: [],
            selected: [],
            loading: false,
            total: 0,
            page: 1,
            pageSize: preferences.pageSize,
            filters: { status: '' },
            saving: false,
            optionsLoading: false,
            versionOptions: [],
            createVisible: false,
            createForm: { product_id: '', plan_version_id: '', period_type: 'standard', reason: '' },
            renewVisible: false,
            renewTarget: null,
            renewForm: { plan_version_id: '', reason: '' },
            changeVisible: false,
            changeTarget: null,
            changeForm: { plan_version_id: '', immediate: false, reason: '' },
            detailVisible: false,
            detailLoading: false,
            detail: null,
        };
    },
    mounted() {
        this.loadTenants();
    },
    methods: {
        formatDateTime,
        containerStatusText(status) {
            return containerStatusMap[status]?.text ?? status;
        },
        containerStatusType(status) {
            return containerStatusMap[status]?.type ?? 'info';
        },
        effectiveStatusText(status) {
            return effectiveStatusMap[status]?.text ?? status;
        },
        effectiveStatusType(status) {
            return effectiveStatusMap[status]?.type ?? 'info';
        },
        versionLabel(version) {
            return `${version.plan_name} · v${version.version_no} · ${version.currency} ${version.price_amount} · ${version.duration_days}天`;
        },
        newKey() {
            return crypto.randomUUID();
        },
        isFuture(period) {
            return period && Date.parse(period.starts_at) > Date.now();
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
                if (this.tenantId) await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '租户加载失败');
            }
        },
        async loadProducts() {
            const response = await listProducts({ limit: 100, offset: 0, status: 'active' });
            const result = response.data.data;
            if (result.ok) this.products = result.items ?? [];
        },
        async loadVersionOptions(productId) {
            this.optionsLoading = true;
            this.versionOptions = [];
            try {
                const plansResponse = await listPlans({
                    product_id: productId,
                    limit: 100,
                    offset: 0,
                    status: 'active',
                });
                const plans = plansResponse.data.data.items ?? [];
                const groups = await Promise.all(
                    plans.map(async (plan) => {
                        const versionsResponse = await listPlanVersions(plan.id, {
                            limit: 100,
                            offset: 0,
                        });
                        const versions = versionsResponse.data.data.items ?? [];
                        return versions
                            .filter((version) => version.status === 'published')
                            .map((version) => ({ ...version, plan_name: plan.name }));
                    }),
                );
                this.versionOptions = groups.flat();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '套餐版本加载失败');
            } finally {
                this.optionsLoading = false;
            }
        },
        onTenantChange() {
            this.page = 1;
            this.load();
        },
        onPage(page) {
            this.page = page;
            this.load();
        },
        onSize(size) {
            this.pageSize = size;
            this.page = 1;
            this.load();
        },
        search() {
            this.page = 1;
            this.load();
        },
        reset() {
            this.filters.status = '';
            this.page = 1;
            this.load();
        },
        async load() {
            if (!this.tenantId) {
                this.items = [];
                this.total = 0;
                return;
            }
            this.loading = true;
            try {
                const response = await listTenantSubscriptions(this.tenantId, {
                    limit: this.pageSize,
                    offset: (this.page - 1) * this.pageSize,
                    status: this.filters.status || undefined,
                });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '订阅加载失败');
                    return;
                }
                this.items = result.items ?? [];
                this.total = Number(result.total ?? 0);
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '订阅加载失败');
            } finally {
                this.loading = false;
            }
        },
        async openCreate() {
            if (!this.tenantId) return;
            await this.loadProducts();
            this.createForm = { product_id: '', plan_version_id: '', period_type: 'standard', reason: '' };
            this.versionOptions = [];
            this.createVisible = true;
        },
        async onCreateProductChange(productId) {
            this.createForm.plan_version_id = '';
            await this.loadVersionOptions(productId);
            this.createForm.plan_version_id = this.versionOptions[0]?.id ?? '';
        },
        async submitCreate() {
            if (!this.createForm.product_id || !this.createForm.plan_version_id) {
                ElMessage.warning('请选择产品和套餐版本');
                return;
            }
            this.saving = true;
            try {
                const response = await createSubscription(this.tenantId, {
                    product_id: this.createForm.product_id,
                    plan_version_id: this.createForm.plan_version_id,
                    period_type: this.createForm.period_type,
                    idempotency_key: this.newKey(),
                    reason: this.createForm.reason || null,
                });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '开通失败');
                    return;
                }
                ElMessage.success('订阅已开通');
                this.createVisible = false;
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '开通失败');
            } finally {
                this.saving = false;
            }
        },
        async openRenew(row) {
            this.renewTarget = row;
            await this.loadVersionOptions(row.product_id);
            this.renewForm = {
                plan_version_id: row.current_period?.plan_version_id ?? this.versionOptions[0]?.id ?? '',
                reason: '',
            };
            this.renewVisible = true;
        },
        async submitRenew() {
            if (!this.renewForm.plan_version_id) {
                ElMessage.warning('请选择套餐版本');
                return;
            }
            this.saving = true;
            try {
                const response = await renewSubscription(this.renewTarget.id, {
                    plan_version_id: this.renewForm.plan_version_id,
                    idempotency_key: this.newKey(),
                    reason: this.renewForm.reason || null,
                });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '续期失败');
                    return;
                }
                ElMessage.success('续期成功');
                this.renewVisible = false;
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '续期失败');
            } finally {
                this.saving = false;
            }
        },
        async openChange(row) {
            this.changeTarget = row;
            await this.loadVersionOptions(row.product_id);
            this.changeForm = {
                plan_version_id: row.current_period?.plan_version_id ?? this.versionOptions[0]?.id ?? '',
                immediate: false,
                reason: '',
            };
            this.changeVisible = true;
        },
        async submitChange() {
            if (!this.changeForm.plan_version_id) {
                ElMessage.warning('请选择套餐版本');
                return;
            }
            this.saving = true;
            try {
                const response = await changeSubscriptionPlan(this.changeTarget.id, {
                    plan_version_id: this.changeForm.plan_version_id,
                    immediate: this.changeForm.immediate,
                    idempotency_key: this.newKey(),
                    reason: this.changeForm.reason || null,
                });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '变更失败');
                    return;
                }
                ElMessage.success('套餐已变更');
                this.changeVisible = false;
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '变更失败');
            } finally {
                this.saving = false;
            }
        },
        async runAction(row, action, label) {
            try {
                await ElMessageBox.confirm(`确定${label}产品「${row.product_name}」的订阅吗？`, '提示', {
                    type: 'warning',
                });
            } catch {
                return;
            }
            try {
                const response = await subscriptionAction(row.id, action, {
                    idempotency_key: this.newKey(),
                });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '操作失败');
                    return;
                }
                ElMessage.success(`已${label}`);
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '操作失败');
            }
        },
        async openDetail(row) {
            this.detailVisible = true;
            this.detailLoading = true;
            this.detail = null;
            try {
                const response = await getSubscription(row.id);
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '详情加载失败');
                    return;
                }
                this.detail = result;
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '详情加载失败');
            } finally {
                this.detailLoading = false;
            }
        },
        async cancelPeriod(period) {
            try {
                await ElMessageBox.confirm('确定取消该未来周期吗？', '提示', { type: 'warning' });
            } catch {
                return;
            }
            try {
                const response = await cancelSubscriptionPeriod(period.id, {
                    idempotency_key: this.newKey(),
                });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '取消失败');
                    return;
                }
                ElMessage.success('周期已取消');
                await this.openDetail({ id: this.detail.subscription.id });
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '取消失败');
            }
        },
    },
};
</script>

<style scoped>
.tenant-select {
    width: 260px;
}
.filter-select {
    width: 140px;
}
.period-range {
    font-size: 12px;
    color: #909399;
}
.muted {
    color: #909399;
}
.section-title {
    margin: 18px 0 8px;
    font-size: 14px;
    font-weight: 600;
    color: #303133;
}
.form-select {
    width: 100%;
}
.form-hint {
    margin-top: 4px;
    font-size: 12px;
    color: #909399;
}
</style>
