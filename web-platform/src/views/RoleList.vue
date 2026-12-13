<template>
    <div>
        <el-card>
            <template #header>
                <div class="card-header">
                    <span>角色列表</span>
                    <div>
                        <el-button size="small" @click="load">刷新</el-button>
                        <el-button v-permission="'platform:role:create'" type="primary" size="small" @click="openCreate">
                            新建角色
                        </el-button>
                    </div>
                </div>
            </template>
            <el-table :data="roles" v-loading="loading" row-key="id">
                <el-table-column prop="code" label="编码" min-width="170" />
                <el-table-column prop="name" label="名称" min-width="140" />
                <el-table-column prop="description" label="描述" min-width="180" show-overflow-tooltip />
                <el-table-column label="类型" width="100">
                    <template #default="{ row }">
                        <el-tag :type="row.is_builtin ? 'warning' : 'info'" size="small">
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
                <el-table-column label="权限" min-width="340">
                    <template #default="{ row }">
                        <div class="perms">
                            <el-tag v-for="p in row.permissions" :key="p.id" size="small" class="perm-tag" :title="p.code">
                                {{ p.name || p.code }}
                            </el-tag>
                            <span v-if="!row.permissions?.length" class="muted">无权限</span>
                        </div>
                    </template>
                </el-table-column>
                <el-table-column label="版本" width="80" prop="version" />
                <el-table-column label="操作" width="200" fixed="right">
                    <template #default="{ row }">
                        <el-button
                            v-if="!row.is_builtin"
                            v-permission="'platform:role:grant_permission'"
                            link
                            type="primary"
                            @click="openPerm(row)"
                        >
                            配置权限
                        </el-button>
                        <el-button
                            v-if="!row.is_builtin"
                            v-permission="'platform:role:update'"
                            link
                            type="primary"
                            @click="openEdit(row)"
                        >
                            编辑
                        </el-button>
                        <el-button
                            v-if="!row.is_builtin"
                            v-permission="'platform:role:delete'"
                            link
                            type="danger"
                            @click="onDelete(row)"
                        >
                            删除
                        </el-button>
                    </template>
                </el-table-column>
                <template #empty><div class="empty-state">暂无角色</div></template>
            </el-table>
                    <div class="list-footer">
                <el-pagination
                    background
                    layout="total, prev, pager, next"
                    :total="Number(total)"
                    :page-size="limit"
                    :current-page="page"
                    @current-change="onPage"
                />
            </div>
</el-card>

        <el-dialog v-model="formVisible" :title="formMode === 'create' ? '新建角色' : '编辑角色'" width="460px">
            <el-form :model="form" label-width="80px">
                <el-form-item label="编码" required>
                    <el-input v-model="form.code" :disabled="formMode === 'edit'" />
                </el-form-item>
                <el-form-item label="名称" required><el-input v-model="form.name" /></el-form-item>
                <el-form-item label="描述"><el-input v-model="form.description" type="textarea" :rows="2" /></el-form-item>
                <el-form-item v-if="formMode === 'edit'" label="状态">
                    <el-switch v-model="form.is_enabled" active-text="启用" inactive-text="停用" />
                </el-form-item>
            </el-form>
            <template #footer>
                <el-button @click="formVisible = false">取消</el-button>
                <el-button type="primary" :loading="saving" @click="submit">保存</el-button>
            </template>
        </el-dialog>

        <el-dialog v-model="permVisible" title="配置角色权限" width="560px">
            <div class="perm-dialog-head">角色：{{ permRole?.name }}</div>
            <div v-for="group in permissionGroups" :key="group.module" class="perm-group">
                <div class="perm-group-title">{{ group.name }}（{{ group.module }}）</div>
                <el-checkbox-group v-model="selectedPerms" class="perm-grid">
                    <el-checkbox v-for="p in group.items" :key="p.id" :value="p.id" :title="p.code">
                        {{ p.name || p.code }}
                    </el-checkbox>
                </el-checkbox-group>
            </div>
            <template #footer>
                <el-button @click="permVisible = false">取消</el-button>
                <el-button type="primary" :loading="saving" @click="submitPerm">保存</el-button>
            </template>
        </el-dialog>
    </div>
</template>

<script>
import { ElMessage, ElMessageBox } from 'element-plus';
import {
    createRole,
    deleteRole,
    listPermissions,
    listRoles,
    replaceRolePermissions,
    updateRole,
} from '@/api/rbac.js';

const moduleNames = {
    tenant: '租户管理',
    member: '平台成员',
    role: '角色权限',
    permission: '权限目录',
    menu: '菜单目录',
    dictionary: '数据字典',
    audit: '日志审计',
    owner: '所有者',
};

export default {
    name: 'RoleList',
    data() {
        return {
            roles: [],
            allPermissions: [],
            loading: false,
            page: 1,
            limit: 20,
            total: 0,
            saving: false,
            formVisible: false,
            formMode: 'create',
            form: { id: null, code: '', name: '', description: '', is_enabled: true, version: 1 },
            permVisible: false,
            permRole: null,
            selectedPerms: [],
        };
    },
    computed: {
        permissionGroups() {
            const map = new Map();
            for (const p of this.allPermissions) {
                if (!map.has(p.module)) map.set(p.module, []);
                map.get(p.module).push(p);
            }
            return [...map.entries()].map(([module, items]) => ({
                module,
                name: moduleNames[module] ?? module,
                items,
            }));
        },
    },
    mounted() {
        this.load();
        this.loadPermissions();
    },
    watch: {
        page() { this.load(); },
    },
    methods: {
        onPage(page) { this.page = page; },
        async load() {
            this.loading = true;
            try {
                const response = await listRoles({ limit: this.limit, offset: (this.page - 1) * this.limit });
                const result = response.data.data;
                if (result.ok) { this.roles = result.roles ?? []; this.total = Number(result.total ?? 0); }
                else ElMessage.error(result.error ?? '加载失败');
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '加载失败');
            } finally {
                this.loading = false;
            }
        },
        async loadPermissions() {
            try {
                const response = await listPermissions();
                const result = response.data.data;
                if (result.ok) this.allPermissions = result.permissions ?? [];
            } catch {
                // 权限目录加载失败时仅影响配置弹窗
            }
        },
        openCreate() {
            this.formMode = 'create';
            this.form = { id: null, code: '', name: '', description: '', is_enabled: true, version: 1 };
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
                const response =
                    this.formMode === 'create'
                        ? await createRole({
                              code: this.form.code,
                              name: this.form.name,
                              description: this.form.description || null,
                          })
                        : await updateRole(this.form.id, {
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
                this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '保存失败');
            } finally {
                this.saving = false;
            }
        },
        async onDelete(row) {
            try {
                await ElMessageBox.confirm(`确定删除角色「${row.name}」吗？`, '提示', { type: 'warning' });
            } catch {
                return;
            }
            try {
                const response = await deleteRole(row.id, row.version);
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '删除失败');
                    return;
                }
                ElMessage.success('已删除');
                this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '删除失败');
            }
        },
        openPerm(row) {
            this.permRole = row;
            this.selectedPerms = (row.permissions ?? []).map((p) => p.id);
            this.permVisible = true;
        },
        async submitPerm() {
            this.saving = true;
            try {
                const response = await replaceRolePermissions(
                    this.permRole.id,
                    this.selectedPerms,
                    this.permRole.version,
                );
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '保存失败');
                    return;
                }
                ElMessage.success('权限已更新');
                this.permVisible = false;
                this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '保存失败');
            } finally {
                this.saving = false;
            }
        },
    },
};
</script>

<style scoped>
.card-header {
    display: flex;
    align-items: center;
    justify-content: space-between;
    font-weight: 600;
}
.perms {
    display: flex;
    gap: 4px;
    flex-wrap: wrap;
}
.perm-tag {
    margin-bottom: 2px;
}
.muted {
    color: #c0c4cc;
    font-size: 12px;
}
.empty-state {
    padding: 40px 0;
    color: #a8abb2;
    text-align: center;
}
.perm-dialog-head {
    margin-bottom: 12px;
    font-size: 13px;
    color: #606266;
}
.perm-group {
    margin-bottom: 14px;
}
.perm-group-title {
    margin-bottom: 6px;
    padding-bottom: 4px;
    border-bottom: 1px solid #ebeef5;
    font-size: 13px;
    font-weight: 600;
    color: #303133;
}
.perm-grid {
    display: grid;
    grid-template-columns: repeat(2, 1fr);
    gap: 6px;
}
.list-footer {
    display: flex;
    justify-content: flex-end;
    margin-top: 12px;
}
</style>
