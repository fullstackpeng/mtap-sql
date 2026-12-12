<template>
    <div>
        <DataTablePage
            title="成员列表"
            description="平台成员与其有效角色；数据来自服务端投影，不含账号凭证。"
            :items="items"
            :loading="loading"
            :total="total"
            :page="page"
            :page-size="pageSize"
            @search="search"
            @reset="reset"
            @refresh="refresh"
            @update:page="onPageChange"
            @update:pageSize="onSizeChange"
        >
            <template #toolbar>
                <span class="toolbar-hint">共 {{ total }} 名成员</span>
            </template>
            <template #filters>
                <el-input
                    v-model="filters.keyword"
                    placeholder="账号 / 显示名"
                    clearable
                    class="filter-input"
                    @keyup.enter="search"
                    @clear="search"
                />
                <el-select v-model="filters.status" placeholder="状态" clearable class="filter-select" @change="search">
                    <el-option label="待激活" value="pending" />
                    <el-option label="活跃" value="active" />
                    <el-option label="已暂停" value="suspended" />
                    <el-option label="已移除" value="removed" />
                </el-select>
            </template>

            <el-table-column prop="user_id" label="用户 ID" width="110" />
            <el-table-column label="账号 / 显示名" min-width="200">
                <template #default="{ row }">
                    <div class="identity">
                        <span class="display-name">{{ row.identity?.display_name ?? '-' }}</span>
                        <span class="username">{{ row.identity?.username ?? '-' }}</span>
                    </div>
                </template>
            </el-table-column>
            <el-table-column label="状态" width="100">
                <template #default="{ row }">
                    <el-tag :type="statusType(row.status)" size="small">{{ statusText(row.status) }}</el-tag>
                </template>
            </el-table-column>
            <el-table-column label="角色" min-width="260">
                <template #default="{ row }">
                    <div class="roles">
                        <el-tag v-for="role in row.roles" :key="role.id" size="small" class="role-tag">
                            {{ role.name }}
                        </el-tag>
                        <span v-if="!row.roles?.length" class="muted">未分配</span>
                    </div>
                </template>
            </el-table-column>
            <el-table-column label="版本" width="80" prop="version" />
            <el-table-column label="操作" width="230" fixed="right">
                <template #default="{ row }">
                    <el-button
                        v-permission="'platform:role:assign'"
                        link
                        type="primary"
                        @click="openRoles(row)"
                    >
                        角色
                    </el-button>
                    <el-button
                        v-if="row.status === 'suspended'"
                        v-permission="'platform:member:resume'"
                        link
                        type="success"
                        @click="onAction(row, 'resume')"
                    >
                        恢复
                    </el-button>
                    <el-button
                        v-if="row.status === 'active'"
                        v-permission="'platform:member:suspend'"
                        link
                        type="warning"
                        @click="onAction(row, 'suspend')"
                    >
                        暂停
                    </el-button>
                    <el-button
                        v-if="row.status !== 'removed'"
                        v-permission="'platform:member:remove'"
                        link
                        type="danger"
                        @click="onAction(row, 'remove')"
                    >
                        移除
                    </el-button>
                </template>
            </el-table-column>
            <template #empty>
                <div class="empty-state">暂无成员</div>
            </template>
        </DataTablePage>

        <el-dialog v-model="roleVisible" :title="`分配角色 - ${roleMember?.identity?.display_name ?? ''}`" width="460px">
            <div v-if="roleMember" class="role-head">
                当前角色：
                <el-tag v-for="r in roleMember.roles" :key="r.id" size="small" class="role-tag">{{ r.name }}</el-tag>
                <span v-if="!roleMember.roles?.length" class="muted">未分配</span>
            </div>
            <el-table :data="allRoles" size="small">
                <el-table-column prop="name" label="角色" min-width="140" />
                <el-table-column prop="code" label="编码" min-width="150" />
                <el-table-column label="操作" width="100">
                    <template #default="{ row }">
                        <el-button link :type="hasRole(row.id) ? 'danger' : 'primary'" @click="toggleRole(row)">
                            {{ hasRole(row.id) ? '撤销' : '分配' }}
                        </el-button>
                    </template>
                </el-table-column>
            </el-table>
        </el-dialog>
    </div>
</template>

<script>
import { ElMessage, ElMessageBox } from 'element-plus';
import DataTablePage from '@/components/DataTablePage.vue';
import { assignRole, listMembers, listRoles, memberAction, revokeRole } from '@/api/rbac.js';
import { preferences, savePreferences } from '@/utils/preferences.js';

const statusMap = {
    pending: { text: '待激活', type: 'warning' },
    active: { text: '活跃', type: 'success' },
    suspended: { text: '已暂停', type: 'danger' },
    removed: { text: '已移除', type: 'info' },
};

export default {
    name: 'MemberList',
    components: { DataTablePage },
    data() {
        return {
            items: [],
            total: 0,
            page: 1,
            pageSize: preferences.pageSize,
            loading: false,
            filters: { keyword: '', status: '' },
            roleVisible: false,
            roleMember: null,
            allRoles: [],
        };
    },
    mounted() {
        this.load();
    },
    methods: {
        async load() {
            this.loading = true;
            try {
                const response = await listMembers({
                    limit: this.pageSize,
                    offset: (this.page - 1) * this.pageSize,
                    status: this.filters.status || undefined,
                });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '加载失败');
                    return;
                }
                this.items = (result.items ?? []).filter((item) => {
                    const kw = this.filters.keyword.trim().toLowerCase();
                    if (!kw) return true;
                    return `${item.identity?.display_name ?? ''} ${item.identity?.username ?? ''}`
                        .toLowerCase()
                        .includes(kw);
                });
                this.total = Number(result.total ?? 0);
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '加载失败');
            } finally {
                this.loading = false;
            }
        },
        search() {
            this.page = 1;
            this.load();
        },
        reset() {
            this.filters = { keyword: '', status: '' };
            this.search();
        },
        refresh() {
            this.load();
        },
        onPageChange(page) {
            this.page = page;
            this.load();
        },
        onSizeChange(pageSize) {
            this.pageSize = pageSize;
            preferences.pageSize = pageSize;
            savePreferences();
            this.page = 1;
            this.load();
        },
        async openRoles(row) {
            this.roleMember = row;
            this.roleVisible = true;
            try {
                const response = await listRoles();
                const result = response.data.data;
                if (result.ok) this.allRoles = result.roles ?? [];
            } catch {
                // 角色列表加载失败时仅影响分配弹窗
            }
        },
        hasRole(roleId) {
            return (this.roleMember?.roles ?? []).some((r) => r.id === roleId);
        },
        async toggleRole(role) {
            const grant = !this.hasRole(role.id);
            try {
                const response = grant
                    ? await assignRole(this.roleMember.id, role.id)
                    : await revokeRole(this.roleMember.id, role.id);
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '操作失败');
                    return;
                }
                ElMessage.success(grant ? '角色已分配' : '角色已撤销');
                this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '操作失败');
            }
        },
        async onAction(row, action) {
            const labels = { suspend: '暂停', resume: '恢复', remove: '移除' };
            try {
                await ElMessageBox.confirm(
                    `确定要${labels[action]}成员「${row.identity?.display_name ?? row.user_id}」吗？`,
                    '成员管理',
                    { type: 'warning' },
                );
            } catch {
                return;
            }
            try {
                const response = await memberAction(row.id, action, { version: row.version });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '操作失败');
                    return;
                }
                ElMessage.success(`${labels[action]}成功`);
                this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '操作失败');
            }
        },
        statusText(status) {
            return statusMap[status]?.text ?? status;
        },
        statusType(status) {
            return statusMap[status]?.type ?? 'info';
        },
    },
};
</script>

<style scoped>
.toolbar-hint {
    font-size: 12px;
    color: #909399;
}
.filter-input {
    width: 220px;
}
.filter-select {
    width: 130px;
}
.identity {
    display: flex;
    flex-direction: column;
}
.username {
    font-size: 12px;
    color: #909399;
}
.roles {
    display: flex;
    gap: 4px;
    flex-wrap: wrap;
}
.role-tag {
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
.role-head {
    display: flex;
    align-items: center;
    gap: 6px;
    margin-bottom: 12px;
    font-size: 13px;
    color: #606266;
}
.role-tag {
    margin-bottom: 2px;
}
</style>
