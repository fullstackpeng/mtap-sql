<template>
    <div class="role-page">
        <div class="page-head">
            <div>
                <h2>角色管理</h2>
                <p>内置角色受保护；自定义角色可配置权限与数据范围。</p>
            </div>
            <div class="page-actions">
                <el-button @click="load">刷新</el-button>
                <el-button type="primary" @click="openCreate">新建角色</el-button>
            </div>
        </div>

        <el-table :data="roles" v-loading="loading" size="small">
            <el-table-column prop="code" label="编码" min-width="160" />
            <el-table-column prop="name" label="名称" min-width="160" />
            <el-table-column prop="description" label="描述" min-width="180" show-overflow-tooltip />
            <el-table-column label="类型" width="90">
                <template #default="{ row }">
                    <el-tag :type="row.is_builtin ? 'info' : 'success'" size="small">
                        {{ row.is_builtin ? '内置' : '自定义' }}
                    </el-tag>
                </template>
            </el-table-column>
            <el-table-column label="状态" width="90">
                <template #default="{ row }">
                    <el-tag :type="row.is_enabled ? 'success' : 'info'" size="small">
                        {{ row.is_enabled ? '启用' : '停用' }}
                    </el-tag>
                </template>
            </el-table-column>
            <el-table-column prop="member_count" label="成员数" width="90" />
            <el-table-column label="权限数" width="90">
                <template #default="{ row }">{{ row.permissions.length }}</template>
            </el-table-column>
            <el-table-column prop="version" label="版本" width="80" />
            <el-table-column label="操作" width="220" fixed="right">
                <template #default="{ row }">
                    <el-button
                        v-if="!row.is_builtin"
                        link
                        type="primary"
                        @click="openEdit(row)"
                    >
                        编辑
                    </el-button>
                    <el-button link type="primary" @click="openPermissions(row)">
                        {{ row.is_builtin ? '查看权限' : '配置权限' }}
                    </el-button>
                    <el-button
                        v-if="!row.is_builtin"
                        link
                        type="danger"
                        @click="removeRole(row)"
                    >
                        删除
                    </el-button>
                </template>
            </el-table-column>
        </el-table>

        <div class="pager">
            <el-pagination
                background
                layout="total, prev, pager, next"
                :total="total"
                :page-size="pageSize"
                :current-page="page"
                @current-change="onPage"
            />
        </div>

        <el-dialog v-model="formVisible" :title="formMode === 'create' ? '新建角色' : '编辑角色'" width="500px">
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
                <el-form-item v-if="formMode === 'edit'" label="状态">
                    <el-switch v-model="form.is_enabled" active-text="启用" inactive-text="停用" />
                </el-form-item>
            </el-form>
            <template #footer>
                <el-button @click="formVisible = false">取消</el-button>
                <el-button type="primary" :loading="saving" @click="submitRole">保存</el-button>
            </template>
        </el-dialog>

        <el-drawer v-model="permissionVisible" :title="`角色权限 · ${selectedRole?.name ?? ''}`" size="680px">
            <el-table :data="permissionRows" size="small" v-loading="permissionLoading">
                <el-table-column width="60">
                    <template #default="{ row }">
                        <el-checkbox v-model="row.checked" :disabled="selectedRole?.is_builtin" />
                    </template>
                </el-table-column>
                <el-table-column prop="code" label="权限编码" min-width="200" />
                <el-table-column prop="name" label="名称" min-width="160" />
                <el-table-column label="数据范围" width="170">
                    <template #default="{ row }">
                        <el-select v-model="row.data_scope" size="small" :disabled="!row.checked || selectedRole?.is_builtin">
                            <el-option v-for="scope in scopeOptions(row)" :key="scope" :label="scopeText(scope)" :value="scope" />
                        </el-select>
                    </template>
                </el-table-column>
                <el-table-column label="指定部门" min-width="220">
                    <template #default="{ row }">
                        <el-tree-select
                            v-if="row.checked && row.data_scope === 'custom_departments'"
                            v-model="row.department_ids"
                            :data="departmentTree"
                            :props="{ label: 'name', children: 'children' }"
                            node-key="id"
                            multiple
                            show-checkbox
                            check-strictly
                            :disabled="selectedRole?.is_builtin"
                            class="form-select"
                        />
                        <span v-else class="muted">-</span>
                    </template>
                </el-table-column>
            </el-table>
            <template #footer>
                <el-button @click="permissionVisible = false">关闭</el-button>
                <el-button
                    v-if="!selectedRole?.is_builtin"
                    type="primary"
                    :loading="saving"
                    @click="savePermissions"
                >
                    保存权限
                </el-button>
            </template>
        </el-drawer>
    </div>
</template>

<script>
import { ElMessage, ElMessageBox } from 'element-plus';
import { useAuthStore } from '@/stores/auth.js';
import { preferences } from '@/utils/preferences.js';
import {
    createRole,
    deleteRole,
    listDepartments,
    listPermissions,
    listRoles,
    replaceRolePermissions,
    updateRole,
} from '@/api/rbac.js';

export default {
    name: 'TenantRoleList',
    data() {
        return {
            auth: useAuthStore(),
            roles: [],
            permissions: [],
            departmentTree: [],
            total: 0,
            page: 1,
            pageSize: preferences.pageSize,
            loading: false,
            saving: false,
            formVisible: false,
            formMode: 'create',
            form: { id: null, code: '', name: '', description: '', is_enabled: true, version: 1 },
            permissionVisible: false,
            permissionLoading: false,
            selectedRole: null,
            permissionRows: [],
        };
    },
    mounted() {
        this.load();
        this.loadPermissions();
        this.loadDepartments();
    },
    methods: {
        tenantId() {
            return this.auth.currentTenant?.tenant_id ?? this.auth.tenants?.[0]?.id ?? null;
        },
        scopeText(scope) {
            return {
                none: '无范围',
                self: '本人',
                department: '本部门',
                department_tree: '部门子树',
                custom_departments: '指定部门',
                all: '本租户全部',
            }[scope] ?? scope;
        },
        scopeOptions(row) {
            return row.scope_kind === 'none'
                ? ['none']
                : ['self', 'department', 'department_tree', 'custom_departments', 'all'];
        },
        onPage(page) {
            this.page = page;
            this.load();
        },
        async loadPermissions() {
            const tenantId = this.tenantId();
            if (!tenantId) return;
            try {
                const response = await listPermissions(tenantId);
                const result = response.data.data;
                if (result.ok) this.permissions = result.items ?? [];
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '权限加载失败');
            }
        },
        async loadDepartments() {
            const tenantId = this.tenantId();
            if (!tenantId) return;
            try {
                const response = await listDepartments(tenantId);
                const result = response.data.data;
                if (!result.ok) return;
                const items = result.items ?? [];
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
                this.departmentTree = roots;
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '部门加载失败');
            }
        },
        async load() {
            const tenantId = this.tenantId();
            if (!tenantId) {
                ElMessage.warning('尚未选择租户');
                return;
            }
            this.loading = true;
            try {
                const response = await listRoles(tenantId, {
                    limit: this.pageSize,
                    offset: (this.page - 1) * this.pageSize,
                });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '角色加载失败');
                    return;
                }
                this.roles = result.items ?? [];
                this.total = Number(result.total ?? 0);
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '角色加载失败');
            } finally {
                this.loading = false;
            }
        },
        openCreate() {
            this.formMode = 'create';
            this.form = { id: null, code: '', name: '', description: '', is_enabled: true, version: 1 };
            this.formVisible = true;
        },
        openEdit(row) {
            this.formMode = 'edit';
            this.form = {
                id: row.id,
                code: row.code,
                name: row.name,
                description: row.description ?? '',
                is_enabled: row.is_enabled,
                version: row.version,
            };
            this.formVisible = true;
        },
        async submitRole() {
            if (!this.form.code || !this.form.name) {
                ElMessage.warning('请填写编码和名称');
                return;
            }
            const tenantId = this.tenantId();
            this.saving = true;
            try {
                const response =
                    this.formMode === 'create'
                        ? await createRole(tenantId, {
                              code: this.form.code,
                              name: this.form.name,
                              description: this.form.description || null,
                          })
                        : await updateRole(tenantId, this.form.id, {
                              name: this.form.name,
                              description: this.form.description || null,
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
        openPermissions(row) {
            this.selectedRole = row;
            const assigned = new Map(
                (row.permissions ?? []).map((item) => [item.permission_id, item]),
            );
            this.permissionRows = this.permissions.map((permission) => ({
                ...permission,
                checked: assigned.has(permission.id),
                data_scope: assigned.get(permission.id)?.data_scope ?? 'none',
                department_ids: assigned.get(permission.id)?.department_ids ?? [],
            }));
            this.permissionVisible = true;
        },
        async savePermissions() {
            const tenantId = this.tenantId();
            this.saving = true;
            try {
                const permissions = this.permissionRows
                    .filter((row) => row.checked)
                    .map((row) => ({
                        permission_id: row.id,
                        data_scope: row.scope_kind === 'none' ? 'none' : row.data_scope,
                        department_ids:
                            row.scope_kind === 'record' && row.data_scope === 'custom_departments'
                                ? row.department_ids ?? []
                                : [],
                    }));
                const response = await replaceRolePermissions(tenantId, this.selectedRole.id, {
                    permissions,
                    version: this.selectedRole.version,
                });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '权限保存失败');
                    return;
                }
                ElMessage.success('权限已保存');
                this.permissionVisible = false;
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '权限保存失败');
            } finally {
                this.saving = false;
            }
        },
        async removeRole(row) {
            try {
                await ElMessageBox.confirm(`确定删除角色「${row.name}」吗？`, '提示', { type: 'warning' });
            } catch {
                return;
            }
            try {
                const response = await deleteRole(this.tenantId(), row.id, row.version);
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '删除失败');
                    return;
                }
                ElMessage.success('角色已删除');
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '删除失败');
            }
        },
    },
};
</script>

<style scoped>
.role-page {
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
.pager {
    display: flex;
    justify-content: flex-end;
}
</style>
