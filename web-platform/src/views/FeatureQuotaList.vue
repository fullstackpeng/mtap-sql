<template>
    <div class="catalog-page">
        <div class="page-head">
            <div>
                <h2 class="page-title">功能与配额</h2>
                <p class="page-description">功能是代码注册的开关，配额定义资源上限与计量方式；退休只阻止新版本引用。</p>
            </div>
            <div class="page-actions">
                <el-select
                    v-model="productId"
                    filterable
                    placeholder="选择产品"
                    class="product-select"
                    @change="loadProduct"
                >
                    <el-option
                        v-for="product in products"
                        :key="product.id"
                        :label="`${product.name}（${product.code}）`"
                        :value="product.id"
                    />
                </el-select>
            </div>
        </div>

        <el-empty v-if="!products.length && !loading" description="暂无产品，请先创建产品" />

        <template v-else>
            <el-card class="summary-card" v-if="product">
                <div class="summary-row">
                    <div>
                        <span class="summary-name">{{ product.name }}</span>
                        <span class="summary-code">{{ product.code }}</span>
                    </div>
                    <el-tag :type="product.status === 'active' ? 'success' : product.status === 'draft' ? 'info' : 'danger'" size="small">
                        {{ product.status === 'active' ? '启用' : product.status === 'draft' ? '草稿' : '已退休' }}
                    </el-tag>
                </div>
            </el-card>

            <el-card v-loading="loading">
                <el-tabs v-model="activeTab">
                    <el-tab-pane label="功能开关" name="features">
                        <div class="tab-toolbar">
                            <el-button
                                v-permission="'platform:product:update'"
                                type="primary"
                                :disabled="!canEdit"
                                @click="openCreate('feature')"
                            >
                                新增功能
                            </el-button>
                        </div>
                        <el-table :data="features" size="small">
                            <el-table-column prop="code" label="编码" min-width="150" />
                            <el-table-column prop="name" label="名称" min-width="160" />
                            <el-table-column prop="description" label="描述" min-width="200" show-overflow-tooltip />
                            <el-table-column label="状态" width="100">
                                <template #default="{ row }">
                                    <el-tag :type="row.status === 'active' ? 'success' : 'info'" size="small">
                                        {{ row.status === 'active' ? '启用' : '已退休' }}
                                    </el-tag>
                                </template>
                            </el-table-column>
                            <el-table-column label="操作" width="150" fixed="right">
                                <template #default="{ row }">
                                    <el-button
                                        v-if="row.status === 'active'"
                                        v-permission="'platform:product:update'"
                                        link
                                        type="primary"
                                        :disabled="!canEdit"
                                        @click="openEdit('feature', row)"
                                    >
                                        编辑
                                    </el-button>
                                    <el-button
                                        v-if="row.status === 'active'"
                                        v-permission="'platform:product:update'"
                                        link
                                        type="danger"
                                        :disabled="!canEdit"
                                        @click="retire('feature', row)"
                                    >
                                        退休
                                    </el-button>
                                </template>
                            </el-table-column>
                        </el-table>
                    </el-tab-pane>

                    <el-tab-pane label="资源配额" name="quotas">
                        <div class="tab-toolbar">
                            <el-button
                                v-permission="'platform:product:update'"
                                type="primary"
                                :disabled="!canEdit"
                                @click="openCreate('quota')"
                            >
                                新增配额
                            </el-button>
                        </div>
                        <el-table :data="quotas" size="small">
                            <el-table-column prop="code" label="编码" min-width="150" />
                            <el-table-column prop="name" label="名称" min-width="160" />
                            <el-table-column label="单位" width="100">
                                <template #default="{ row }">{{ unitText(row.unit) }}</template>
                            </el-table-column>
                            <el-table-column label="计量方式" width="120">
                                <template #default="{ row }">{{ meterText(row.meter_type) }}</template>
                            </el-table-column>
                            <el-table-column prop="description" label="描述" min-width="180" show-overflow-tooltip />
                            <el-table-column label="状态" width="100">
                                <template #default="{ row }">
                                    <el-tag :type="row.status === 'active' ? 'success' : 'info'" size="small">
                                        {{ row.status === 'active' ? '启用' : '已退休' }}
                                    </el-tag>
                                </template>
                            </el-table-column>
                            <el-table-column label="操作" width="150" fixed="right">
                                <template #default="{ row }">
                                    <el-button
                                        v-if="row.status === 'active'"
                                        v-permission="'platform:product:update'"
                                        link
                                        type="primary"
                                        :disabled="!canEdit"
                                        @click="openEdit('quota', row)"
                                    >
                                        编辑
                                    </el-button>
                                    <el-button
                                        v-if="row.status === 'active'"
                                        v-permission="'platform:product:update'"
                                        link
                                        type="danger"
                                        :disabled="!canEdit"
                                        @click="retire('quota', row)"
                                    >
                                        退休
                                    </el-button>
                                </template>
                            </el-table-column>
                        </el-table>
                    </el-tab-pane>
                </el-tabs>
            </el-card>
        </template>

        <el-dialog v-model="formVisible" :title="dialogTitle" width="480px">
            <el-form :model="form" label-width="82px">
                <el-form-item label="编码" required>
                    <el-input v-model="form.code" :disabled="formMode === 'edit'" placeholder="小写字母开头" />
                </el-form-item>
                <el-form-item label="名称" required>
                    <el-input v-model="form.name" maxlength="100" />
                </el-form-item>
                <template v-if="formKind === 'quota'">
                    <el-form-item label="单位" required>
                        <el-select v-model="form.unit" class="form-select" :disabled="formMode === 'edit'">
                            <el-option label="数量（count）" value="count" />
                            <el-option label="字节（bytes）" value="bytes" />
                            <el-option label="请求数（requests）" value="requests" />
                        </el-select>
                    </el-form-item>
                    <el-form-item label="计量方式" required>
                        <el-select v-model="form.meter_type" class="form-select" :disabled="formMode === 'edit'">
                            <el-option label="当前占用（gauge）" value="gauge" />
                            <el-option label="自然月累计（monthly_counter）" value="monthly_counter" />
                        </el-select>
                    </el-form-item>
                </template>
                <el-form-item label="描述">
                    <el-input v-model="form.description" type="textarea" :rows="3" maxlength="1000" />
                </el-form-item>
            </el-form>
            <template #footer>
                <el-button @click="formVisible = false">取消</el-button>
                <el-button type="primary" :loading="saving" @click="submit">保存</el-button>
            </template>
        </el-dialog>
    </div>
</template>

<script>
import { ElMessage, ElMessageBox } from 'element-plus';
import {
    createFeature,
    createQuota,
    getProduct,
    listProducts,
    retireFeature,
    retireQuota,
    updateFeature,
    updateQuota,
} from '@/api/product.js';

export default {
    name: 'FeatureQuotaList',
    data() {
        return {
            products: [],
            productId: '',
            product: null,
            features: [],
            quotas: [],
            activeTab: 'features',
            loading: false,
            formVisible: false,
            formMode: 'create',
            formKind: 'feature',
            saving: false,
            form: {
                id: null,
                code: '',
                name: '',
                description: '',
                unit: 'count',
                meter_type: 'gauge',
                version: 1,
            },
        };
    },
    computed: {
        canEdit() {
            return this.product && this.product.status !== 'retired';
        },
        dialogTitle() {
            const label = this.formKind === 'feature' ? '功能' : '配额';
            return `${this.formMode === 'create' ? '新增' : '编辑'}${label}`;
        },
    },
    mounted() {
        this.loadProducts();
    },
    methods: {
        unitText(value) {
            return { count: '数量', bytes: '字节', requests: '请求数' }[value] ?? value;
        },
        meterText(value) {
            return { gauge: '当前占用', monthly_counter: '自然月累计' }[value] ?? value;
        },
        async loadProducts() {
            this.loading = true;
            try {
                const response = await listProducts({ limit: 100, offset: 0 });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '产品加载失败');
                    return;
                }
                this.products = result.items ?? [];
                const queryId = this.$route.query.product_id;
                const matched = this.products.find((item) => item.id === String(queryId));
                this.productId = matched?.id ?? this.products[0]?.id ?? '';
                if (this.productId) await this.loadProduct();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '产品加载失败');
            } finally {
                this.loading = false;
            }
        },
        async loadProduct() {
            if (!this.productId) return;
            this.loading = true;
            try {
                const response = await getProduct(this.productId);
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '产品加载失败');
                    return;
                }
                this.product = result.product;
                this.features = result.features ?? [];
                this.quotas = result.quotas ?? [];
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '产品加载失败');
            } finally {
                this.loading = false;
            }
        },
        openCreate(kind) {
            this.formKind = kind;
            this.formMode = 'create';
            this.form = {
                id: null,
                code: '',
                name: '',
                description: '',
                unit: 'count',
                meter_type: 'gauge',
                version: 1,
            };
            this.formVisible = true;
        },
        openEdit(kind, row) {
            this.formKind = kind;
            this.formMode = 'edit';
            this.form = { ...row, description: row.description ?? '' };
            this.formVisible = true;
        },
        async submit() {
            if (!this.form.code || !this.form.name) {
                ElMessage.warning('请填写编码和名称');
                return;
            }
            this.saving = true;
            try {
                let response;
                if (this.formKind === 'feature') {
                    response =
                        this.formMode === 'create'
                            ? await createFeature(this.productId, {
                                  code: this.form.code,
                                  name: this.form.name,
                                  description: this.form.description || null,
                              })
                            : await updateFeature(this.form.id, {
                                  name: this.form.name,
                                  description: this.form.description || null,
                                  version: this.form.version,
                              });
                } else {
                    response =
                        this.formMode === 'create'
                            ? await createQuota(this.productId, {
                                  code: this.form.code,
                                  name: this.form.name,
                                  unit: this.form.unit,
                                  meter_type: this.form.meter_type,
                                  description: this.form.description || null,
                              })
                            : await updateQuota(this.form.id, {
                                  name: this.form.name,
                                  description: this.form.description || null,
                                  version: this.form.version,
                              });
                }
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '保存失败');
                    return;
                }
                ElMessage.success('已保存');
                this.formVisible = false;
                await this.loadProduct();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '保存失败');
            } finally {
                this.saving = false;
            }
        },
        async retire(kind, row) {
            try {
                await ElMessageBox.confirm(`确定退休「${row.name}」吗？`, '提示', { type: 'warning' });
            } catch {
                return;
            }
            try {
                const response =
                    kind === 'feature' ? await retireFeature(row.id, row.version) : await retireQuota(row.id, row.version);
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '操作失败');
                    return;
                }
                ElMessage.success('已退休');
                await this.loadProduct();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '操作失败');
            }
        },
    },
};
</script>

<style scoped>
.catalog-page {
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
.product-select {
    width: 260px;
}
.summary-card {
    border: none;
}
.summary-row {
    display: flex;
    align-items: center;
    justify-content: space-between;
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
.tab-toolbar {
    display: flex;
    justify-content: flex-end;
    margin-bottom: 12px;
}
.form-select {
    width: 100%;
}
</style>
