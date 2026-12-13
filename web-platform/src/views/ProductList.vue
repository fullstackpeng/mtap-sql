<template>
    <div>
        <DataTablePage
            ref="page"
            title="产品管理"
            description="维护产品目录；产品编码创建后不可修改，已退休产品不能新增套餐版本。"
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
                <el-button v-permission="'platform:product:create'" type="primary" @click="openCreate">
                    新建产品
                </el-button>
            </template>

            <template #filters>
                <el-input
                    v-model="filters.keyword"
                    placeholder="产品编码 / 名称"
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

            <el-table-column prop="code" label="编码" min-width="160" />
            <el-table-column prop="name" label="名称" min-width="160" />
            <el-table-column label="状态" width="100">
                <template #default="{ row }">
                    <el-tag :type="statusType(row.status)" size="small">{{ statusText(row.status) }}</el-tag>
                </template>
            </el-table-column>
            <el-table-column prop="feature_count" label="功能" width="80" />
            <el-table-column prop="quota_count" label="配额" width="80" />
            <el-table-column prop="plan_count" label="套餐" width="80" />
            <el-table-column label="创建时间" width="180">
                <template #default="{ row }">{{ formatDateTime(row.created_at) }}</template>
            </el-table-column>
            <el-table-column label="操作" fixed="right" width="320">
                <template #default="{ row }">
                    <el-button
                        v-if="row.status !== 'retired'"
                        link
                        type="primary"
                        v-permission="'platform:product:update'"
                        @click="openEdit(row)"
                    >
                        编辑
                    </el-button>
                    <el-button link type="primary" @click="openFeatures(row)">功能与配额</el-button>
                    <el-button link type="primary" @click="openPlans(row)">套餐</el-button>
                    <el-button
                        v-if="row.status === 'draft'"
                        v-permission="'platform:product:update'"
                        link
                        type="success"
                        @click="runAction(row, 'activate', '启用')"
                    >
                        启用
                    </el-button>
                    <el-button
                        v-if="row.status === 'active'"
                        v-permission="'platform:product:retire'"
                        link
                        type="danger"
                        @click="runAction(row, 'retire', '退休')"
                    >
                        退休
                    </el-button>
                </template>
            </el-table-column>
        </DataTablePage>

        <el-dialog v-model="formVisible" :title="formMode === 'create' ? '新建产品' : '编辑产品'" width="480px">
            <el-form :model="form" label-width="76px">
                <el-form-item label="编码" required>
                    <el-input v-model="form.code" :disabled="formMode === 'edit'" placeholder="如 core" />
                    <div class="form-hint">小写字母开头，仅字母、数字、下划线，创建后不可修改</div>
                </el-form-item>
                <el-form-item label="名称" required>
                    <el-input v-model="form.name" maxlength="100" placeholder="产品名称" />
                </el-form-item>
                <el-form-item label="描述">
                    <el-input v-model="form.description" type="textarea" :rows="3" maxlength="1000" />
                </el-form-item>
                <el-form-item v-if="formMode === 'edit'" label="版本">
                    <el-input :model-value="form.version" disabled />
                </el-form-item>
            </el-form>
            <template #footer>
                <el-button @click="formVisible = false">取消</el-button>
                <el-button type="primary" :loading="formLoading" @click="submitForm">保存</el-button>
            </template>
        </el-dialog>
    </div>
</template>

<script>
import { ElMessage, ElMessageBox } from 'element-plus';
import DataTablePage from '@/components/DataTablePage.vue';
import { createProduct, listProducts, productAction, updateProduct } from '@/api/product.js';
import { formatDateTime } from '@/utils/format.js';
import { preferences } from '@/utils/preferences.js';

const statusMap = {
    draft: { text: '草稿', type: 'info' },
    active: { text: '启用', type: 'success' },
    retired: { text: '已退休', type: 'danger' },
};

export default {
    name: 'ProductList',
    components: { DataTablePage },
    data() {
        return {
            items: [],
            selected: [],
            loading: false,
            total: 0,
            page: 1,
            pageSize: preferences.pageSize,
            filters: { keyword: '', status: '' },
            keywordTimer: null,
            formVisible: false,
            formMode: 'create',
            formLoading: false,
            form: { id: null, code: '', name: '', description: '', version: 1 },
        };
    },
    mounted() {
        this.load();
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
            this.filters = { keyword: '', status: '' };
            this.page = 1;
            this.load();
        },
        async load() {
            this.loading = true;
            try {
                const response = await listProducts({
                    limit: this.pageSize,
                    offset: (this.page - 1) * this.pageSize,
                    status: this.filters.status || undefined,
                    keyword: this.filters.keyword || undefined,
                });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '产品加载失败');
                    return;
                }
                this.items = result.items ?? [];
                this.total = Number(result.total ?? 0);
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '产品加载失败');
            } finally {
                this.loading = false;
            }
        },
        openCreate() {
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
            this.formLoading = true;
            try {
                const response =
                    this.formMode === 'create'
                        ? await createProduct({
                              code: this.form.code,
                              name: this.form.name,
                              description: this.form.description || null,
                          })
                        : await updateProduct(this.form.id, {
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
                this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '保存失败');
            } finally {
                this.formLoading = false;
            }
        },
        async runAction(row, action, label) {
            try {
                await ElMessageBox.confirm(`确定${label}产品「${row.name}」吗？`, '提示', { type: 'warning' });
            } catch {
                return;
            }
            try {
                const response = await productAction(row.id, action, { version: row.version });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '操作失败');
                    return;
                }
                ElMessage.success(`已${label}`);
                this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '操作失败');
            }
        },
        openFeatures(row) {
            this.$router.push({ name: 'features', query: { product_id: row.id } });
        },
        openPlans(row) {
            this.$router.push({ name: 'plans', query: { product_id: row.id } });
        },
    },
};
</script>

<style scoped>
.filter-input {
    width: 220px;
}
.filter-select {
    width: 140px;
}
.form-hint {
    margin-top: 4px;
    font-size: 12px;
    color: #909399;
}
</style>
