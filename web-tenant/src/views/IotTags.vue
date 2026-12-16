<template>
    <div class="iot-page">
        <div class="page-head">
            <div>
                <h2>标签预设</h2>
                <p>标签分类与预设标签由本租户自行维护；可设置单选或多选，用于设备打标与筛选。</p>
            </div>
            <div class="page-actions">
                <el-button @click="load">刷新</el-button>
                <el-button v-if="canManage" type="primary" @click="openCreateDimension">新建标签分类</el-button>
            </div>
        </div>

        <div v-if="!loading && !dimensions.length" class="empty">
            暂无标签分类，请点击“新建标签分类”开始配置。
        </div>

        <el-card v-for="dim in dimensions" :key="dim.id" shadow="never" class="dimension-card">
            <template #header>
                <div class="dimension-head">
                    <div class="dimension-title">
                        <strong>{{ dim.name }}</strong>
                        <span class="muted">{{ dim.code }}</span>
                        <el-tag size="small" :type="dim.allow_multiple ? 'primary' : 'info'">
                            {{ dim.allow_multiple ? '可多选' : '单选' }}
                        </el-tag>
                        <el-tag size="small" :type="dim.is_enabled ? 'success' : 'info'">
                            {{ dim.is_enabled ? '启用' : '停用' }}
                        </el-tag>
                        <span class="muted">排序 {{ dim.sort_order }}</span>
                    </div>
                    <div v-if="canManage" class="dimension-actions">
                        <el-button size="small" type="primary" @click="openCreateOption(dim)">新增标签</el-button>
                        <el-button size="small" @click="openEditDimension(dim)">编辑分类</el-button>
                        <el-button size="small" type="danger" plain @click="removeDimension(dim)">删除分类</el-button>
                    </div>
                </div>
            </template>
            <el-table :data="dim.options ?? []" size="small">
                <el-table-column prop="name" label="标签名称" min-width="140" />
                <el-table-column prop="code" label="标签编码" min-width="150" />
                <el-table-column prop="sort_order" label="排序" width="80" />
                <el-table-column label="状态" width="80">
                    <template #default="{ row }">
                        <el-tag size="small" :type="row.is_enabled ? 'success' : 'info'">
                            {{ row.is_enabled ? '启用' : '停用' }}
                        </el-tag>
                    </template>
                </el-table-column>
                <el-table-column v-if="canManage" label="操作" width="140">
                    <template #default="{ row }">
                        <el-button link type="primary" @click="openEditOption(dim, row)">编辑</el-button>
                        <el-button link type="danger" @click="removeOption(dim, row)">删除</el-button>
                    </template>
                </el-table-column>
            </el-table>
        </el-card>

        <el-dialog v-model="dimensionVisible" :title="dimensionForm.id ? '编辑标签分类' : '新建标签分类'" width="480px">
            <el-form :model="dimensionForm" label-width="90px">
                <el-form-item label="分类编码" required>
                    <el-input v-model="dimensionForm.code" :disabled="Boolean(dimensionForm.id)" placeholder="如 factory（提交自动转小写）" />
                </el-form-item>
                <el-form-item label="分类名称" required>
                    <el-input v-model="dimensionForm.name" maxlength="100" placeholder="如 厂区" />
                </el-form-item>
                <el-form-item label="选择方式">
                    <el-switch v-model="dimensionForm.allow_multiple" active-text="可多选" inactive-text="单选" />
                </el-form-item>
                <el-form-item label="排序">
                    <el-input-number v-model="dimensionForm.sort_order" :min="-9999" :max="9999" />
                </el-form-item>
                <el-form-item v-if="dimensionForm.id" label="启用">
                    <el-switch v-model="dimensionForm.is_enabled" active-text="启用" inactive-text="停用" />
                </el-form-item>
            </el-form>
            <template #footer>
                <el-button @click="dimensionVisible = false">取消</el-button>
                <el-button type="primary" :loading="saving" @click="submitDimension">保存</el-button>
            </template>
        </el-dialog>

        <el-dialog v-model="optionVisible" :title="optionForm.id ? '编辑标签' : '新增标签'" width="480px">
            <el-form :model="optionForm" label-width="90px">
                <el-form-item label="所属分类">
                    <el-input :model-value="optionDimensionName" disabled />
                </el-form-item>
                <el-form-item label="标签编码" required>
                    <el-input v-model="optionForm.code" :disabled="Boolean(optionForm.id)" placeholder="如 factory_1（提交自动转小写）" />
                </el-form-item>
                <el-form-item label="标签名称" required>
                    <el-input v-model="optionForm.name" maxlength="100" placeholder="如 一厂区" />
                </el-form-item>
                <el-form-item label="排序">
                    <el-input-number v-model="optionForm.sort_order" :min="-9999" :max="9999" />
                </el-form-item>
                <el-form-item v-if="optionForm.id" label="启用">
                    <el-switch v-model="optionForm.is_enabled" active-text="启用" inactive-text="停用" />
                </el-form-item>
            </el-form>
            <template #footer>
                <el-button @click="optionVisible = false">取消</el-button>
                <el-button type="primary" :loading="saving" @click="submitOption">保存</el-button>
            </template>
        </el-dialog>
    </div>
</template>

<script>
import { ElMessage, ElMessageBox } from 'element-plus';
import { useAuthStore } from '@/stores/auth.js';
import {
    createTagDimension,
    createTagOption,
    deleteTagDimension,
    deleteTagOption,
    listTags,
    updateTagDimension,
    updateTagOption,
} from '@/api/iot';

function emptyDimensionForm() {
    return {
        id: null,
        code: '',
        name: '',
        allow_multiple: false,
        sort_order: 0,
        is_enabled: true,
        version: 1,
    };
}

function emptyOptionForm() {
    return {
        id: null,
        dimension_id: null,
        code: '',
        name: '',
        sort_order: 0,
        is_enabled: true,
        version: 1,
    };
}

export default {
    name: 'TenantIotTags',
    data() {
        return {
            auth: useAuthStore(),
            dimensions: [],
            loading: false,
            saving: false,
            dimensionVisible: false,
            dimensionForm: emptyDimensionForm(),
            optionVisible: false,
            optionForm: emptyOptionForm(),
            optionDimensionName: '',
        };
    },
    computed: {
        tenantId() {
            return this.auth.currentTenant?.tenant_id ?? this.auth.tenants?.[0]?.id ?? null;
        },
        canManage() {
            return this.auth.permissions.includes('tenant:iot:manage');
        },
    },
    mounted() {
        this.load();
    },
    methods: {
        normalizeCode(value) {
            return String(value ?? '').trim().toLowerCase();
        },
        isCodeValid(code) {
            return /^[a-z0-9][a-z0-9_-]{1,63}$/.test(code);
        },
        async load() {
            if (!this.tenantId) return;
            this.loading = true;
            try {
                const response = await listTags(this.tenantId);
                const data = response.data.data;
                if (!data.ok) {
                    ElMessage.error(data.error ?? '标签加载失败');
                    return;
                }
                this.dimensions = data.dimensions ?? [];
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '标签加载失败');
            } finally {
                this.loading = false;
            }
        },
        openCreateDimension() {
            this.dimensionForm = emptyDimensionForm();
            this.dimensionVisible = true;
        },
        openEditDimension(dim) {
            this.dimensionForm = {
                id: dim.id,
                code: dim.code,
                name: dim.name,
                allow_multiple: dim.allow_multiple,
                sort_order: dim.sort_order,
                is_enabled: dim.is_enabled,
                version: dim.version,
            };
            this.dimensionVisible = true;
        },
        async submitDimension() {
            const form = this.dimensionForm;
            const name = String(form.name ?? '').trim();
            if (form.id) {
                if (!name) {
                    ElMessage.warning('请填写分类名称');
                    return;
                }
                this.saving = true;
                try {
                    const response = await updateTagDimension(this.tenantId, form.id, {
                        name,
                        allow_multiple: form.allow_multiple,
                        sort_order: Number(form.sort_order),
                        is_enabled: form.is_enabled,
                        version: form.version,
                    });
                    if (!response.data.data.ok) {
                        ElMessage.error(response.data.data.error ?? '保存失败');
                        return;
                    }
                    ElMessage.success('分类已更新');
                    this.dimensionVisible = false;
                    await this.load();
                } catch (error) {
                    ElMessage.error(error.response?.data?.code ?? '保存失败');
                } finally {
                    this.saving = false;
                }
                return;
            }
            const code = this.normalizeCode(form.code);
            if (!code || !name) {
                ElMessage.warning('请填写分类编码和名称');
                return;
            }
            if (!this.isCodeValid(code)) {
                ElMessage.warning('分类编码需为小写字母、数字、下划线或连字符，长度 2-64 位');
                return;
            }
            this.saving = true;
            try {
                const response = await createTagDimension(this.tenantId, {
                    code,
                    name,
                    allow_multiple: form.allow_multiple,
                    sort_order: Number(form.sort_order),
                });
                if (!response.data.data.ok) {
                    ElMessage.error(response.data.data.error ?? '创建失败');
                    return;
                }
                ElMessage.success('分类已创建');
                this.dimensionVisible = false;
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '创建失败');
            } finally {
                this.saving = false;
            }
        },
        async removeDimension(dim) {
            try {
                await ElMessageBox.confirm(
                    `确定删除标签分类「${dim.name}」吗？其下预设标签和设备上的该分类标签关联将一并删除。`,
                    '提示',
                    { type: 'warning' },
                );
            } catch {
                return;
            }
            try {
                const response = await deleteTagDimension(this.tenantId, dim.id, dim.version);
                if (!response.data.data.ok) {
                    ElMessage.error(response.data.data.error ?? '删除失败');
                    return;
                }
                ElMessage.success('分类已删除');
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '删除失败');
            }
        },
        openCreateOption(dim) {
            this.optionForm = { ...emptyOptionForm(), dimension_id: dim.id, sort_order: 0 };
            this.optionDimensionName = dim.name;
            this.optionVisible = true;
        },
        openEditOption(dim, option) {
            this.optionForm = {
                id: option.id,
                dimension_id: dim.id,
                code: option.code,
                name: option.name,
                sort_order: option.sort_order,
                is_enabled: option.is_enabled,
                version: option.version,
            };
            this.optionDimensionName = dim.name;
            this.optionVisible = true;
        },
        async submitOption() {
            const form = this.optionForm;
            const name = String(form.name ?? '').trim();
            if (form.id) {
                if (!name) {
                    ElMessage.warning('请填写标签名称');
                    return;
                }
                this.saving = true;
                try {
                    const response = await updateTagOption(this.tenantId, form.id, {
                        name,
                        sort_order: Number(form.sort_order),
                        is_enabled: form.is_enabled,
                        version: form.version,
                    });
                    if (!response.data.data.ok) {
                        ElMessage.error(response.data.data.error ?? '保存失败');
                        return;
                    }
                    ElMessage.success('标签已更新');
                    this.optionVisible = false;
                    await this.load();
                } catch (error) {
                    ElMessage.error(error.response?.data?.code ?? '保存失败');
                } finally {
                    this.saving = false;
                }
                return;
            }
            const code = this.normalizeCode(form.code);
            if (!code || !name) {
                ElMessage.warning('请填写标签编码和名称');
                return;
            }
            if (!this.isCodeValid(code)) {
                ElMessage.warning('标签编码需为小写字母、数字、下划线或连字符，长度 2-64 位');
                return;
            }
            this.saving = true;
            try {
                const response = await createTagOption(this.tenantId, form.dimension_id, {
                    code,
                    name,
                    sort_order: Number(form.sort_order),
                });
                if (!response.data.data.ok) {
                    ElMessage.error(response.data.data.error ?? '创建失败');
                    return;
                }
                ElMessage.success('标签已创建');
                this.optionVisible = false;
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '创建失败');
            } finally {
                this.saving = false;
            }
        },
        async removeOption(dim, option) {
            try {
                await ElMessageBox.confirm(
                    `确定删除标签「${option.name}」吗？已关联该标签的设备将移除该标签。`,
                    '提示',
                    { type: 'warning' },
                );
            } catch {
                return;
            }
            try {
                const response = await deleteTagOption(this.tenantId, option.id, option.version);
                if (!response.data.data.ok) {
                    ElMessage.error(response.data.data.error ?? '删除失败');
                    return;
                }
                ElMessage.success('标签已删除');
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '删除失败');
            }
        },
    },
};
</script>

<style scoped>
.iot-page { display: flex; flex-direction: column; gap: 16px; }
.page-head { display: flex; justify-content: space-between; align-items: flex-start; }
.page-head h2 { margin: 0; font-size: 20px; color: #1f2d3d; }
.page-head p { margin: 6px 0 0; font-size: 13px; color: #909399; }
.page-actions { display: flex; gap: 8px; }
.dimension-card { border-radius: 8px; }
.dimension-head { display: flex; justify-content: space-between; align-items: center; gap: 12px; }
.dimension-title { display: flex; align-items: center; gap: 8px; min-width: 0; }
.dimension-actions { display: flex; gap: 8px; }
.muted { color: #909399; font-size: 12px; }
.empty { padding: 24px 0; text-align: center; color: #909399; font-size: 13px; }
</style>
