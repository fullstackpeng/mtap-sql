<template>
    <div>
        <el-card>
            <template #header>
                <div class="card-header">
                    <span>菜单目录</span>
                    <el-button size="small" @click="load">刷新</el-button>
                </div>
            </template>
            <el-alert
                class="notice"
                type="info"
                :closable="false"
                show-icon
                title="菜单由数据库迁移维护，不在运行时编辑；停用/隐藏的菜单不会出现在用户侧。"
            />
            <el-table
                :data="menuTree"
                v-loading="loading"
                row-key="id"
                :tree-props="{ children: 'children', hasChildren: 'hasChildren' }"
                default-expand-all
            >
                <el-table-column prop="name" label="名称" min-width="200" />
                <el-table-column prop="code" label="编码" min-width="190" />
                <el-table-column label="类型" width="90">
                    <template #default="{ row }">
                        <el-tag :type="row.kind === 'group' ? 'warning' : 'info'" size="small">
                            {{ row.kind === 'group' ? '分组' : '页面' }}
                        </el-tag>
                    </template>
                </el-table-column>
                <el-table-column label="路由 / 组件" min-width="220">
                    <template #default="{ row }">
                        <span v-if="row.kind === 'page'">{{ row.route_path }} ({{ row.component_key }})</span>
                        <span v-else class="muted">-</span>
                    </template>
                </el-table-column>
                <el-table-column prop="permission_code" label="权限码" min-width="190" />
                <el-table-column label="排序" width="70" prop="sort_order" />
                <el-table-column label="状态" width="150">
                    <template #default="{ row }">
                        <div class="flags">
                            <el-tag :type="row.is_enabled ? 'success' : 'info'" size="small">
                                {{ row.is_enabled ? '启用' : '停用' }}
                            </el-tag>
                            <el-tag :type="row.is_visible ? 'success' : 'info'" size="small">
                                {{ row.is_visible ? '显示' : '隐藏' }}
                            </el-tag>
                        </div>
                    </template>
                </el-table-column>
                <template #empty><div class="empty-state">暂无菜单</div></template>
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
    </div>
</template>

<script>
import { ElMessage } from 'element-plus';
import { listMenus } from '@/api/rbac.js';

export default {
    name: 'MenuList',
    data() {
        return { items: [], loading: false, page: 1, limit: 20, total: 0 };
    },
    computed: {
        menuTree() {
            const map = new Map();
            for (const item of this.items) map.set(item.id, { ...item, children: [] });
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
    },
    mounted() {
        this.load();
    },
    watch: {
        page() { this.load(); },
    },
    methods: {
        onPage(page) { this.page = page; },
        async load() {
            this.loading = true;
            try {
                const response = await listMenus({ limit: this.limit, offset: (this.page - 1) * this.limit });
                const result = response.data.data;
                if (result.ok) { this.items = result.items ?? []; this.total = Number(result.total ?? 0); }
                else ElMessage.error(result.error ?? '加载失败');
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '加载失败');
            } finally {
                this.loading = false;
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
.notice {
    margin-bottom: 16px;
}
.flags {
    display: flex;
    gap: 4px;
    flex-wrap: wrap;
}
.muted {
    color: #c0c4cc;
}
.empty-state {
    padding: 40px 0;
    color: #a8abb2;
    text-align: center;
}
.list-footer {
    display: flex;
    justify-content: flex-end;
    margin-top: 12px;
}
</style>
