<template>
    <div class="department-page">
        <div class="page-head">
            <div>
                <h2>部门管理</h2>
                <p>维护租户部门树；部门删除前必须没有子部门和成员。</p>
            </div>
            <div class="page-actions">
                <el-button @click="load">刷新</el-button>
                <el-button type="primary" @click="openCreate()">新建部门</el-button>
            </div>
        </div>

        <el-table
            :data="tree"
            v-loading="loading"
            row-key="id"
            :tree-props="{ children: 'children' }"
            default-expand-all
        >
            <el-table-column prop="name" label="部门名称" min-width="220" />
            <el-table-column prop="code" label="编码" min-width="150" />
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
            <el-table-column label="操作" width="280" fixed="right">
                <template #default="{ row }">
                    <el-button link type="primary" @click="openCreate(row)">新增子部门</el-button>
                    <el-button link type="primary" @click="openEdit(row)">编辑</el-button>
                    <el-button
                        v-if="row.parent_id"
                        link
                        type="primary"
                        @click="openMove(row)"
                    >
                        移动
                    </el-button>
                    <el-button
                        v-if="row.parent_id"
                        link
                        type="danger"
                        @click="remove(row)"
                    >
                        删除
                    </el-button>
                </template>
            </el-table-column>
        </el-table>

        <el-dialog v-model="formVisible" :title="formMode === 'create' ? '新建部门' : '编辑部门'" width="500px">
            <el-form :model="form" label-width="90px">
                <el-form-item v-if="formMode === 'create'" label="上级部门" required>
                    <el-tree-select
                        v-model="form.parent_id"
                        :data="tree"
                        :props="{ label: 'name', children: 'children' }"
                        node-key="id"
                        check-strictly
                        class="form-select"
                    />
                </el-form-item>
                <el-form-item v-if="formMode === 'create'" label="编码" required>
                    <el-input v-model="form.code" placeholder="小写字母开头" />
                </el-form-item>
                <el-form-item label="名称" required>
                    <el-input v-model="form.name" maxlength="100" />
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

        <el-dialog v-model="moveVisible" title="移动部门" width="480px">
            <el-form :model="moveForm" label-width="90px">
                <el-form-item label="目标上级" required>
                    <el-tree-select
                        v-model="moveForm.parent_id"
                        :data="tree"
                        :props="{ label: 'name', children: 'children' }"
                        node-key="id"
                        check-strictly
                        class="form-select"
                    />
                </el-form-item>
            </el-form>
            <template #footer>
                <el-button @click="moveVisible = false">取消</el-button>
                <el-button type="primary" :loading="saving" @click="submitMove">移动</el-button>
            </template>
        </el-dialog>
    </div>
</template>

<script>
import { ElMessage, ElMessageBox } from 'element-plus';
import { useAuthStore } from '@/stores/auth.js';
import {
    createDepartment,
    deleteDepartment,
    listDepartments,
    moveDepartment,
    updateDepartment,
} from '@/api/rbac.js';

export default {
    name: 'TenantDepartmentList',
    data() {
        return {
            auth: useAuthStore(),
            items: [],
            tree: [],
            loading: false,
            saving: false,
            formVisible: false,
            formMode: 'create',
            form: {
                id: null,
                parent_id: '',
                code: '',
                name: '',
                sort_order: 0,
                is_enabled: true,
                version: 1,
            },
            moveVisible: false,
            moveTarget: null,
            moveForm: { parent_id: '', version: 1 },
        };
    },
    mounted() {
        this.load();
    },
    methods: {
        tenantId() {
            return this.auth.currentTenant?.tenant_id ?? this.auth.tenants?.[0]?.id ?? null;
        },
        buildTree(items) {
            const map = new Map(items.map((item) => [item.id, { ...item, children: [] }]));
            const roots = [];
            for (const item of map.values()) {
                if (item.parent_id && map.has(item.parent_id)) {
                    map.get(item.parent_id).children.push(item);
                } else {
                    roots.push(item);
                }
            }
            const sort = (nodes) => {
                nodes.sort((a, b) => a.sort_order - b.sort_order || Number(a.id) - Number(b.id));
                for (const node of nodes) sort(node.children);
            };
            sort(roots);
            return roots;
        },
        async load() {
            const tenantId = this.tenantId();
            if (!tenantId) {
                ElMessage.warning('尚未选择租户');
                return;
            }
            this.loading = true;
            try {
                const response = await listDepartments(tenantId);
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '部门加载失败');
                    return;
                }
                this.items = result.items ?? [];
                this.tree = this.buildTree(this.items);
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '部门加载失败');
            } finally {
                this.loading = false;
            }
        },
        openCreate(parent) {
            const root = this.items.find((item) => !item.parent_id);
            this.formMode = 'create';
            this.form = {
                id: null,
                parent_id: parent?.id ?? root?.id ?? '',
                code: '',
                name: '',
                sort_order: 0,
                is_enabled: true,
                version: 1,
            };
            this.formVisible = true;
        },
        openEdit(row) {
            this.formMode = 'edit';
            this.form = {
                id: row.id,
                parent_id: row.parent_id,
                code: row.code,
                name: row.name,
                sort_order: row.sort_order,
                is_enabled: row.is_enabled,
                version: row.version,
            };
            this.formVisible = true;
        },
        async submit() {
            if (!this.form.name || (this.formMode === 'create' && (!this.form.code || !this.form.parent_id))) {
                ElMessage.warning('请填写上级部门、编码和名称');
                return;
            }
            this.saving = true;
            try {
                const tenantId = this.tenantId();
                const response =
                    this.formMode === 'create'
                        ? await createDepartment(tenantId, {
                              parent_id: this.form.parent_id,
                              code: this.form.code,
                              name: this.form.name,
                              sort_order: this.form.sort_order,
                          })
                        : await updateDepartment(tenantId, this.form.id, {
                              name: this.form.name,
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
        openMove(row) {
            this.moveTarget = row;
            this.moveForm = { parent_id: row.parent_id, version: row.version };
            this.moveVisible = true;
        },
        async submitMove() {
            if (!this.moveForm.parent_id) {
                ElMessage.warning('请选择目标上级部门');
                return;
            }
            this.saving = true;
            try {
                const response = await moveDepartment(this.tenantId(), this.moveTarget.id, this.moveForm);
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '移动失败');
                    return;
                }
                ElMessage.success('部门已移动');
                this.moveVisible = false;
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '移动失败');
            } finally {
                this.saving = false;
            }
        },
        async remove(row) {
            try {
                await ElMessageBox.confirm(`确定删除部门「${row.name}」吗？`, '提示', { type: 'warning' });
            } catch {
                return;
            }
            try {
                const response = await deleteDepartment(this.tenantId(), row.id, row.version);
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '删除失败');
                    return;
                }
                ElMessage.success('部门已删除');
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '删除失败');
            }
        },
    },
};
</script>

<style scoped>
.department-page {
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
.form-select {
    width: 100%;
}
</style>
