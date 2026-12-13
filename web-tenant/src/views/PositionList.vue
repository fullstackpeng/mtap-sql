<template>
    <div class="position-page">
        <div class="page-head">
            <div>
                <h2>岗位管理</h2>
                <p>岗位表达组织职能，不自动授予系统权限；删除前必须解除成员关联。</p>
            </div>
            <div class="page-actions">
                <el-button @click="load">刷新</el-button>
                <el-button type="primary" @click="openCreate">新建岗位</el-button>
            </div>
        </div>

        <el-table :data="items" v-loading="loading" size="small">
            <el-table-column prop="code" label="编码" min-width="160" />
            <el-table-column prop="name" label="名称" min-width="160" />
            <el-table-column prop="description" label="描述" min-width="220" show-overflow-tooltip />
            <el-table-column prop="member_count" label="成员数" width="90" />
            <el-table-column prop="sort_order" label="排序" width="80" />
            <el-table-column label="状态" width="90">
                <template #default="{ row }">
                    <el-tag :type="row.is_enabled ? 'success' : 'info'" size="small">
                        {{ row.is_enabled ? '启用' : '停用' }}
                    </el-tag>
                </template>
            </el-table-column>
            <el-table-column prop="version" label="版本" width="80" />
            <el-table-column label="操作" width="160" fixed="right">
                <template #default="{ row }">
                    <el-button link type="primary" @click="openEdit(row)">编辑</el-button>
                    <el-button link type="danger" @click="remove(row)">删除</el-button>
                </template>
            </el-table-column>
        </el-table>

        <el-dialog v-model="formVisible" :title="formMode === 'create' ? '新建岗位' : '编辑岗位'" width="500px">
            <el-form :model="form" label-width="80px">
                <el-form-item label="编码" required>
                    <el-input v-model="form.code" :disabled="formMode === 'edit'" placeholder="小写字母开头" />
                </el-form-item>
                <el-form-item label="名称" required>
                    <el-input v-model="form.name" maxlength="100" />
                </el-form-item>
                <el-form-item label="描述">
                    <el-input v-model="form.description" type="textarea" :rows="2" maxlength="1000" />
                </el-form-item>
                <el-form-item label="排序">
                    <el-input-number v-model="form.sort_order" :min="0" />
                </el-form-item>
                <el-form-item v-if="formMode === 'edit'" label="状态">
                    <el-switch v-model="form.is_enabled" active-text="启用" inactive-text="停用" />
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
import { useAuthStore } from '@/stores/auth.js';
import {
    createPosition,
    deletePosition,
    listPositions,
    updatePosition,
} from '@/api/rbac.js';

export default {
    name: 'TenantPositionList',
    data() {
        return {
            auth: useAuthStore(),
            items: [],
            loading: false,
            saving: false,
            formVisible: false,
            formMode: 'create',
            form: {
                id: null,
                code: '',
                name: '',
                description: '',
                sort_order: 0,
                is_enabled: true,
                version: 1,
            },
        };
    },
    mounted() {
        this.load();
    },
    methods: {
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
                const response = await listPositions(tenantId);
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '岗位加载失败');
                    return;
                }
                this.items = result.items ?? [];
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '岗位加载失败');
            } finally {
                this.loading = false;
            }
        },
        openCreate() {
            this.formMode = 'create';
            this.form = {
                id: null,
                code: '',
                name: '',
                description: '',
                sort_order: 0,
                is_enabled: true,
                version: 1,
            };
            this.formVisible = true;
        },
        openEdit(row) {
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
                const tenantId = this.tenantId();
                const response =
                    this.formMode === 'create'
                        ? await createPosition(tenantId, {
                              code: this.form.code,
                              name: this.form.name,
                              description: this.form.description || null,
                              sort_order: this.form.sort_order,
                          })
                        : await updatePosition(tenantId, this.form.id, {
                              name: this.form.name,
                              description: this.form.description || null,
                              sort_order: this.form.sort_order,
                              is_enabled: this.form.is_enabled,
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
        async remove(row) {
            try {
                await ElMessageBox.confirm(`确定删除岗位「${row.name}」吗？`, '提示', { type: 'warning' });
            } catch {
                return;
            }
            try {
                const response = await deletePosition(this.tenantId(), row.id, row.version);
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '删除失败');
                    return;
                }
                ElMessage.success('岗位已删除');
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '删除失败');
            }
        },
    },
};
</script>

<style scoped>
.position-page {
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
.page-actions {
    display: flex;
    gap: 8px;
}
</style>
