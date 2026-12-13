<template>
    <div>
        <DataTablePage
            ref="page"
            title="套餐版本"
            description="套餐版本发布后价格、周期与权益不可修改；已发布版本只能退休，旧订阅不受新版本影响。"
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
                    v-model="filters.product_id"
                    filterable
                    clearable
                    placeholder="全部产品"
                    class="product-select"
                    @change="search"
                >
                    <el-option
                        v-for="product in products"
                        :key="product.id"
                        :label="`${product.name}（${product.code}）`"
                        :value="product.id"
                    />
                </el-select>
                <el-button
                    v-permission="'platform:plan:create'"
                    type="primary"
                    :disabled="!filters.product_id"
                    @click="openCreate"
                >
                    新建套餐
                </el-button>
            </template>

            <template #filters>
                <el-input
                    v-model="filters.keyword"
                    placeholder="套餐编码 / 名称"
                    clearable
                    class="filter-input"
                    @input="onKeywordInput"
                    @keyup.enter="search"
                    @clear="search"
                />
                <el-select v-model="filters.status" placeholder="状态" clearable class="filter-select" @change="search">
                    <el-option label="草稿" value="draft" />
                    <el-option label="启用" value="active" />
                    <el-option label="已退休" value="retired" />
                </el-select>
            </template>

            <el-table-column prop="product_name" label="产品" min-width="150" />
            <el-table-column prop="code" label="套餐编码" min-width="150" />
            <el-table-column prop="name" label="套餐名称" min-width="160" />
            <el-table-column label="状态" width="100">
                <template #default="{ row }">
                    <el-tag :type="statusType(row.status)" size="small">{{ statusText(row.status) }}</el-tag>
                </template>
            </el-table-column>
            <el-table-column prop="version_count" label="版本数" width="90" />
            <el-table-column label="已发布版本" width="110">
                <template #default="{ row }">{{ row.published_version_no ?? '-' }}</template>
            </el-table-column>
            <el-table-column label="操作" fixed="right" width="300">
                <template #default="{ row }">
                    <el-button link type="primary" @click="openVersions(row)">版本</el-button>
                    <el-button
                        v-permission="'platform:plan:update'"
                        link
                        type="primary"
                        :disabled="row.status === 'retired'"
                        @click="openEdit(row)"
                    >
                        编辑
                    </el-button>
                    <el-button
                        v-if="row.status === 'draft'"
                        v-permission="'platform:plan:update'"
                        link
                        type="success"
                        @click="runAction(row, 'activate', '启用')"
                    >
                        启用
                    </el-button>
                    <el-button
                        v-if="row.status === 'active'"
                        v-permission="'platform:plan:retire'"
                        link
                        type="danger"
                        @click="runAction(row, 'retire', '退休')"
                    >
                        退休
                    </el-button>
                </template>
            </el-table-column>
        </DataTablePage>

        <el-dialog v-model="formVisible" :title="formMode === 'create' ? '新建套餐' : '编辑套餐'" width="480px">
            <el-form :model="form" label-width="76px">
                <el-form-item label="产品">
                    <el-input :model-value="currentProductLabel" disabled />
                </el-form-item>
                <el-form-item label="编码" required>
                    <el-input v-model="form.code" :disabled="formMode === 'edit'" placeholder="如 basic" />
                </el-form-item>
                <el-form-item label="名称" required>
                    <el-input v-model="form.name" maxlength="100" />
                </el-form-item>
                <el-form-item label="描述">
                    <el-input v-model="form.description" type="textarea" :rows="3" maxlength="1000" />
                </el-form-item>
            </el-form>
            <template #footer>
                <el-button @click="formVisible = false">取消</el-button>
                <el-button type="primary" :loading="saving" @click="submitForm">保存</el-button>
            </template>
        </el-dialog>

        <el-drawer v-model="versionsVisible" :title="`套餐版本 · ${currentPlan?.name ?? ''}`" size="720px">
            <div class="drawer-toolbar">
                <el-button
                    v-permission="'platform:plan:update'"
                    type="primary"
                    :disabled="currentPlan?.status === 'retired'"
                    @click="openCreateVersion"
                >
                    新建草稿版本
                </el-button>
                <el-button @click="loadVersions">刷新</el-button>
            </div>
            <el-table :data="versions" size="small" v-loading="versionsLoading">
                <el-table-column prop="version_no" label="版本" width="70" />
                <el-table-column label="状态" width="100">
                    <template #default="{ row }">
                        <el-tag :type="versionStatusType(row.status)" size="small">
                            {{ versionStatusText(row.status) }}
                        </el-tag>
                    </template>
                </el-table-column>
                <el-table-column label="价格" width="120">
                    <template #default="{ row }">{{ row.currency }} {{ row.price_amount }}</template>
                </el-table-column>
                <el-table-column prop="duration_days" label="周期(天)" width="90" />
                <el-table-column prop="trial_days" label="试用(天)" width="90" />
                <el-table-column label="发布时间" min-width="170">
                    <template #default="{ row }">{{ formatDateTime(row.published_at) || '-' }}</template>
                </el-table-column>
                <el-table-column label="操作" width="130" fixed="right">
                    <template #default="{ row }">
                        <el-button link type="primary" @click="openVersion(row)">
                            {{ row.status === 'draft' ? '配置权益' : '查看' }}
                        </el-button>
                    </template>
                </el-table-column>
            </el-table>
            <div class="drawer-pager">
                <el-pagination
                    background
                    layout="total, prev, pager, next"
                    :total="versionsTotal"
                    :page-size="versionsPageSize"
                    :current-page="versionsPage"
                    @current-change="onVersionsPage"
                />
            </div>
        </el-drawer>

        <el-dialog v-model="versionCreateVisible" title="新建草稿版本" width="480px">
            <el-form :model="versionCreateForm" label-width="90px">
                <el-form-item label="币种" required>
                    <el-input v-model="versionCreateForm.currency" maxlength="3" placeholder="CNY" />
                </el-form-item>
                <el-form-item label="价格" required>
                    <el-input v-model="versionCreateForm.price_amount" placeholder="如 99.00" />
                </el-form-item>
                <el-form-item label="周期(天)" required>
                    <el-input-number v-model="versionCreateForm.duration_days" :min="1" :max="3660" />
                </el-form-item>
                <el-form-item label="试用(天)">
                    <el-input-number v-model="versionCreateForm.trial_days" :min="0" :max="90" />
                </el-form-item>
            </el-form>
            <template #footer>
                <el-button @click="versionCreateVisible = false">取消</el-button>
                <el-button type="primary" :loading="versionSaving" @click="submitCreateVersion">创建</el-button>
            </template>
        </el-dialog>

        <el-dialog v-model="versionVisible" :title="versionTitle" width="760px">
            <div v-loading="versionLoading">
                <el-descriptions v-if="version" :column="3" border size="small" class="version-meta">
                    <el-descriptions-item label="版本号">#{{ version.version?.version_no }}</el-descriptions-item>
                    <el-descriptions-item label="状态">
                        <el-tag :type="versionStatusType(version.version?.status)" size="small">
                            {{ versionStatusText(version.version?.status) }}
                        </el-tag>
                    </el-descriptions-item>
                    <el-descriptions-item label="价格">{{ version.version?.currency }} {{ version.version?.price_amount }}</el-descriptions-item>
                    <el-descriptions-item label="周期">{{ version.version?.duration_days }} 天</el-descriptions-item>
                    <el-descriptions-item label="试用">{{ version.version?.trial_days }} 天</el-descriptions-item>
                    <el-descriptions-item label="发布时间">{{ formatDateTime(version.version?.published_at) || '-' }}</el-descriptions-item>
                </el-descriptions>

                <template v-if="version?.version?.status === 'draft'">
                    <div class="section-title">功能开关</div>
                    <el-table :data="featureRows" size="small">
                        <el-table-column prop="code" label="编码" min-width="140" />
                        <el-table-column prop="name" label="名称" min-width="150" />
                        <el-table-column label="状态" width="90">
                            <template #default="{ row }">
                                <el-tag :type="row.status === 'active' ? 'success' : 'info'" size="small">
                                    {{ row.status === 'active' ? '启用' : '已退休' }}
                                </el-tag>
                            </template>
                        </el-table-column>
                        <el-table-column label="包含" width="100">
                            <template #default="{ row }">
                                <el-switch v-model="row.is_enabled" :disabled="row.status !== 'active'" />
                            </template>
                        </el-table-column>
                    </el-table>

                    <div class="section-title">资源配额</div>
                    <el-table :data="quotaRows" size="small">
                        <el-table-column prop="code" label="编码" min-width="130" />
                        <el-table-column prop="name" label="名称" min-width="150" />
                        <el-table-column label="计量" width="100">
                            <template #default="{ row }">{{ meterText(row.meter_type) }}</template>
                        </el-table-column>
                        <el-table-column label="无限" width="80">
                            <template #default="{ row }">
                                <el-switch v-model="row.is_unlimited" :disabled="row.status !== 'active'" />
                            </template>
                        </el-table-column>
                        <el-table-column label="上限" min-width="130">
                            <template #default="{ row }">
                                <el-input
                                    v-model="row.limit_value"
                                    :disabled="row.is_unlimited || row.status !== 'active'"
                                    placeholder="非负整数"
                                />
                            </template>
                        </el-table-column>
                    </el-table>

                    <div class="dialog-actions">
                        <el-button
                            v-permission="'platform:plan:update'"
                            type="primary"
                            :loading="versionSaving"
                            @click="saveEntitlements"
                        >
                            保存权益
                        </el-button>
                        <el-button
                            v-permission="'platform:plan:publish'"
                            type="success"
                            :loading="versionSaving"
                            @click="publishVersion"
                        >
                            发布版本
                        </el-button>
                    </div>
                </template>

                <template v-else-if="version">
                    <div class="section-title">已包含功能</div>
                    <el-table :data="version?.features ?? []" size="small">
                        <el-table-column prop="code" label="编码" min-width="140" />
                        <el-table-column prop="name" label="名称" min-width="160" />
                        <el-table-column label="包含" width="100">
                            <template #default="{ row }">{{ row.is_enabled ? '是' : '否' }}</template>
                        </el-table-column>
                    </el-table>
                    <div class="section-title">配额上限</div>
                    <el-table :data="version?.quotas ?? []" size="small">
                        <el-table-column prop="code" label="编码" min-width="140" />
                        <el-table-column prop="name" label="名称" min-width="160" />
                        <el-table-column label="上限" width="120">
                            <template #default="{ row }">{{ row.is_unlimited ? '无限' : row.limit_value }}</template>
                        </el-table-column>
                    </el-table>
                    <div class="dialog-actions" v-if="version?.version?.status === 'published'">
                        <el-button
                            v-permission="'platform:plan:retire'"
                            type="danger"
                            :loading="versionSaving"
                            @click="retireVersion"
                        >
                            退休该版本
                        </el-button>
                    </div>
                </template>
            </div>
        </el-dialog>
    </div>
</template>

<script>
import { ElMessage, ElMessageBox } from 'element-plus';
import DataTablePage from '@/components/DataTablePage.vue';
import {
    createPlan,
    createPlanVersion,
    getPlanVersion,
    getProduct,
    listPlanVersions,
    listPlans,
    listProducts,
    planAction,
    publishPlanVersion,
    replacePlanEntitlements,
    retirePlanVersion,
    updatePlan,
} from '@/api/product.js';
import { formatDateTime } from '@/utils/format.js';
import { preferences } from '@/utils/preferences.js';

const statusMap = {
    draft: { text: '草稿', type: 'info' },
    active: { text: '启用', type: 'success' },
    retired: { text: '已退休', type: 'danger' },
};

const versionStatusMap = {
    draft: { text: '草稿', type: 'info' },
    published: { text: '已发布', type: 'success' },
    retired: { text: '已退休', type: 'danger' },
};

export default {
    name: 'PlanList',
    components: { DataTablePage },
    data() {
        return {
            products: [],
            catalogFeatures: [],
            catalogQuotas: [],
            items: [],
            selected: [],
            loading: false,
            total: 0,
            page: 1,
            pageSize: preferences.pageSize,
            filters: { product_id: '', status: '', keyword: '' },
            keywordTimer: null,
            formVisible: false,
            formMode: 'create',
            saving: false,
            form: { id: null, code: '', name: '', description: '', version: 1 },
            versionsVisible: false,
            versionsLoading: false,
            currentPlan: null,
            versions: [],
            versionsPage: 1,
            versionsPageSize: 20,
            versionsTotal: 0,
            versionCreateVisible: false,
            versionSaving: false,
            versionCreateForm: { currency: 'CNY', price_amount: '0.00', duration_days: 365, trial_days: 0 },
            versionVisible: false,
            versionLoading: false,
            version: null,
            featureRows: [],
            quotaRows: [],
        };
    },
    computed: {
        currentProductLabel() {
            const product = this.products.find((item) => item.id === this.filters.product_id);
            return product ? `${product.name}（${product.code}）` : '-';
        },
        versionTitle() {
            return this.version?.version ? `套餐版本 #${this.version.version.version_no}` : '套餐版本';
        },
    },
    mounted() {
        this.loadProducts();
    },
    beforeUnmount() {
        if (this.keywordTimer) clearTimeout(this.keywordTimer);
    },
    methods: {
        formatDateTime,
        statusText(status) {
            return statusMap[status]?.text ?? status;
        },
        statusType(status) {
            return statusMap[status]?.type ?? 'info';
        },
        versionStatusText(status) {
            return versionStatusMap[status]?.text ?? status;
        },
        versionStatusType(status) {
            return versionStatusMap[status]?.type ?? 'info';
        },
        meterText(value) {
            return { gauge: '当前占用', monthly_counter: '自然月累计' }[value] ?? value;
        },
        async loadProducts() {
            try {
                const response = await listProducts({ limit: 100, offset: 0 });
                const result = response.data.data;
                if (result.ok) {
                    this.products = result.items ?? [];
                    const queryId = this.$route.query.product_id;
                    if (queryId && this.products.some((item) => item.id === String(queryId))) {
                        this.filters.product_id = String(queryId);
                    }
                }
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '产品加载失败');
            }
            await this.load();
        },
        onKeywordInput() {
            if (this.keywordTimer) clearTimeout(this.keywordTimer);
            this.keywordTimer = setTimeout(() => this.search(), 300);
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
            this.filters = { product_id: this.filters.product_id, status: '', keyword: '' };
            this.page = 1;
            this.load();
        },
        async load() {
            this.loading = true;
            try {
                const response = await listPlans({
                    product_id: this.filters.product_id || undefined,
                    limit: this.pageSize,
                    offset: (this.page - 1) * this.pageSize,
                    status: this.filters.status || undefined,
                    keyword: this.filters.keyword || undefined,
                });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '套餐加载失败');
                    return;
                }
                this.items = result.items ?? [];
                this.total = Number(result.total ?? 0);
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '套餐加载失败');
            } finally {
                this.loading = false;
            }
        },
        openCreate() {
            if (!this.filters.product_id) {
                ElMessage.warning('请先选择产品');
                return;
            }
            this.formMode = 'create';
            this.form = { id: null, code: '', name: '', description: '', version: 1 };
            this.formVisible = true;
        },
        openEdit(row) {
            this.formMode = 'edit';
            this.form = {
                id: row.id,
                code: row.code,
                name: row.name,
                description: row.description ?? '',
                version: row.version,
            };
            this.formVisible = true;
        },
        async submitForm() {
            if (!this.form.code || !this.form.name) {
                ElMessage.warning('请填写编码和名称');
                return;
            }
            this.saving = true;
            try {
                const response =
                    this.formMode === 'create'
                        ? await createPlan({
                              product_id: this.filters.product_id,
                              code: this.form.code,
                              name: this.form.name,
                              description: this.form.description || null,
                          })
                        : await updatePlan(this.form.id, {
                              name: this.form.name,
                              description: this.form.description || null,
                              version: this.form.version,
                          });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '保存失败');
                    return;
                }
                ElMessage.success('已保存');
                this.formVisible = false;
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '保存失败');
            } finally {
                this.saving = false;
            }
        },
        async runAction(row, action, label) {
            try {
                await ElMessageBox.confirm(`确定${label}套餐「${row.name}」吗？`, '提示', { type: 'warning' });
            } catch {
                return;
            }
            try {
                const response = await planAction(row.id, action, { version: row.version });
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
        async openVersions(row) {
            this.currentPlan = row;
            this.versionsPage = 1;
            this.versionsVisible = true;
            await this.loadCatalog(row.product_id);
            await this.loadVersions();
        },
        onVersionsPage(page) {
            this.versionsPage = page;
            this.loadVersions();
        },
        async loadVersions() {
            if (!this.currentPlan) return;
            this.versionsLoading = true;
            try {
                const response = await listPlanVersions(this.currentPlan.id, {
                    limit: this.versionsPageSize,
                    offset: (this.versionsPage - 1) * this.versionsPageSize,
                });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '版本加载失败');
                    return;
                }
                this.versions = result.items ?? [];
                this.versionsTotal = Number(result.total ?? 0);
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '版本加载失败');
            } finally {
                this.versionsLoading = false;
            }
        },
        async loadCatalog(productId) {
            if (!productId) return;
            try {
                const response = await getProduct(productId);
                const result = response.data.data;
                if (result.ok) {
                    this.catalogFeatures = result.features ?? [];
                    this.catalogQuotas = result.quotas ?? [];
                }
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '产品目录加载失败');
            }
        },
        openCreateVersion() {
            this.versionCreateForm = { currency: 'CNY', price_amount: '0.00', duration_days: 365, trial_days: 0 };
            this.versionCreateVisible = true;
        },
        async submitCreateVersion() {
            if (!this.currentPlan) return;
            this.versionSaving = true;
            try {
                const response = await createPlanVersion(this.currentPlan.id, this.versionCreateForm);
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '版本创建失败');
                    return;
                }
                ElMessage.success('草稿版本已创建');
                this.versionCreateVisible = false;
                this.versionsPage = 1;
                await this.loadVersions();
                await this.load();
                const created = this.versions.find((item) => item.id === result.plan_version_id);
                if (created) await this.openVersion(created);
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '版本创建失败');
            } finally {
                this.versionSaving = false;
            }
        },
        async openVersion(row) {
            this.versionVisible = true;
            this.versionLoading = true;
            try {
                const response = await getPlanVersion(row.id);
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '版本加载失败');
                    return;
                }
                this.version = result;
                this.buildRows();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '版本加载失败');
            } finally {
                this.versionLoading = false;
            }
        },
        buildRows() {
            if (!this.version) return;
            const versionFeatures = new Map((this.version.features ?? []).map((item) => [item.feature_id, item]));
            const versionQuotas = new Map((this.version.quotas ?? []).map((item) => [item.quota_id, item]));
            this.featureRows = this.catalogFeatures.map((feature) => {
                const current = versionFeatures.get(feature.id);
                return {
                    feature_id: feature.id,
                    code: feature.code,
                    name: feature.name,
                    status: feature.status,
                    is_enabled: current?.is_enabled ?? false,
                };
            });
            this.quotaRows = this.catalogQuotas.map((quota) => {
                const current = versionQuotas.get(quota.id);
                return {
                    quota_id: quota.id,
                    code: quota.code,
                    name: quota.name,
                    meter_type: quota.meter_type,
                    status: quota.status,
                    is_unlimited: current?.is_unlimited ?? false,
                    limit_value: current?.limit_value ?? '0',
                };
            });
        },
        async saveEntitlements() {
            if (!this.version) return;
            this.versionSaving = true;
            try {
                const features = this.featureRows
                    .filter((row) => row.status === 'active')
                    .map((row) => ({ feature_id: row.feature_id, is_enabled: row.is_enabled }));
                const quotas = this.quotaRows
                    .filter((row) => row.status === 'active')
                    .map((row) => ({
                        quota_id: row.quota_id,
                        is_unlimited: row.is_unlimited,
                        limit_value: row.is_unlimited ? null : String(row.limit_value || '0'),
                    }));
                const response = await replacePlanEntitlements(this.version.version.id, {
                    features,
                    quotas,
                    version: this.version.version.version,
                });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '权益保存失败');
                    return;
                }
                ElMessage.success('权益已保存');
                await this.loadVersions();
                const refreshed = this.versions.find((item) => item.id === this.version.version.id);
                if (refreshed) await this.openVersion(refreshed);
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '权益保存失败');
            } finally {
                this.versionSaving = false;
            }
        },
        async publishVersion() {
            if (!this.version) return;
            try {
                await ElMessageBox.confirm('发布后价格、周期与权益不可修改，确认发布？', '发布确认', {
                    type: 'warning',
                    confirmButtonText: '发布',
                });
            } catch {
                return;
            }
            this.versionSaving = true;
            try {
                const response = await publishPlanVersion(this.version.version.id, {
                    version: this.version.version.version,
                });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '发布失败');
                    return;
                }
                ElMessage.success('版本已发布');
                await this.loadVersions();
                await this.load();
                const refreshed = this.versions.find((item) => item.id === this.version.version.id);
                if (refreshed) await this.openVersion(refreshed);
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '发布失败');
            } finally {
                this.versionSaving = false;
            }
        },
        async retireVersion() {
            if (!this.version) return;
            try {
                await ElMessageBox.confirm('退休后该版本不能用于新订阅，已有周期继续有效，确认退休？', '提示', {
                    type: 'warning',
                });
            } catch {
                return;
            }
            this.versionSaving = true;
            try {
                const response = await retirePlanVersion(this.version.version.id, {
                    version: this.version.version.version,
                });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '操作失败');
                    return;
                }
                ElMessage.success('版本已退休');
                await this.loadVersions();
                const refreshed = this.versions.find((item) => item.id === this.version.version.id);
                if (refreshed) await this.openVersion(refreshed);
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '操作失败');
            } finally {
                this.versionSaving = false;
            }
        },
    },
};
</script>

<style scoped>
.product-select {
    width: 240px;
}
.filter-input {
    width: 220px;
}
.filter-select {
    width: 140px;
}
.drawer-toolbar {
    display: flex;
    justify-content: flex-end;
    gap: 8px;
    margin-bottom: 12px;
}
.drawer-pager {
    display: flex;
    justify-content: flex-end;
    margin-top: 12px;
}
.version-meta {
    margin-bottom: 18px;
}
.section-title {
    margin: 18px 0 8px;
    font-size: 14px;
    font-weight: 600;
    color: #303133;
}
.dialog-actions {
    display: flex;
    justify-content: flex-end;
    gap: 8px;
    margin-top: 18px;
}
</style>
