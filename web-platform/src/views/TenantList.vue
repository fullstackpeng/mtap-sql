<template>
    <div>
        <DataTablePage
            title="租户列表"
            description="查看平台下的租户；筛选、分页与数据范围均由服务端控制。"
            :items="items"
            :loading="loading"
            v-model:selected="selected"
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
                <el-button v-permission="'platform:tenant:create'" type="primary" @click="notReady('新建租户')">
                    新建租户
                </el-button>
                <el-button :disabled="selected.length === 0" @click="notReady('批量操作')">批量操作</el-button>
            </template>

            <template #filters>
                <el-input
                    v-model="filters.keyword"
                    placeholder="租户编码 / 名称"
                    clearable
                    class="filter-input"
                    @keyup.enter="search"
                />
                <el-select v-model="filters.status" placeholder="状态" clearable class="filter-select">
                    <el-option label="待开通" value="pending" />
                    <el-option label="活跃" value="active" />
                    <el-option label="已暂停" value="suspended" />
                    <el-option label="已关闭" value="closed" />
                </el-select>
            </template>

            <el-table-column type="selection" width="48" />
            <el-table-column prop="code" label="编码" min-width="160" />
            <el-table-column prop="name" label="名称" min-width="180" />
            <el-table-column label="状态" width="110">
                <template #default="{ row }">
                    <el-tag :type="statusType(row.status)" size="small">{{ statusText(row.status) }}</el-tag>
                </template>
            </el-table-column>
            <el-table-column label="创建时间" width="180">
                <template #default="{ row }">{{ formatDateTime(row.created_at) }}</template>
            </el-table-column>
            <el-table-column label="操作" width="150">
                <template #default="{ row }">
                    <el-button link type="primary" @click="openDetail(row)">详情</el-button>
                    <el-button link type="primary" @click="notReady('编辑租户')">编辑</el-button>
                </template>
            </el-table-column>
        </DataTablePage>

        <el-drawer v-model="detailVisible" title="租户详情" size="420px">
            <el-descriptions :column="1" border v-if="current">
                <el-descriptions-item label="ID">{{ current.id }}</el-descriptions-item>
                <el-descriptions-item label="编码">{{ current.code }}</el-descriptions-item>
                <el-descriptions-item label="名称">{{ current.name }}</el-descriptions-item>
                <el-descriptions-item label="状态">{{ statusText(current.status) }}</el-descriptions-item>
                <el-descriptions-item label="所有者成员">{{ current.owner_member_id ?? '-' }}</el-descriptions-item>
                <el-descriptions-item label="创建时间">{{ formatDateTime(current.created_at) }}</el-descriptions-item>
            </el-descriptions>
        </el-drawer>
    </div>
</template>

<script>
import { ElMessage } from 'element-plus';
import DataTablePage from '@/components/DataTablePage.vue';
import { listTenants } from '@/api/platform.js';
import { formatDateTime } from '@/utils/format.js';
import { preferences, savePreferences } from '@/utils/preferences.js';

const statusMap = {
    pending: { text: '待开通', type: 'warning' },
    active: { text: '活跃', type: 'success' },
    suspended: { text: '已暂停', type: 'danger' },
    closed: { text: '已关闭', type: 'info' },
};

export default {
    name: 'TenantList',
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
            detailVisible: false,
            current: null,
        };
    },
    mounted() {
        this.load();
    },
    methods: {
        formatDateTime,
        async load() {
            this.loading = true;
            try {
                const response = await listTenants({
                    limit: this.pageSize,
                    offset: (this.page - 1) * this.pageSize,
                    status: this.filters.status || undefined,
                    keyword: this.filters.keyword || undefined,
                });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '列表加载失败');
                    this.items = [];
                    this.total = 0;
                    return;
                }
                this.items = result.items ?? [];
                this.total = Number(result.total ?? 0);
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '列表加载失败');
                this.items = [];
                this.total = 0;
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
        refresh() {
            this.load();
        },
        openDetail(row) {
            this.current = row;
            this.detailVisible = true;
        },
        statusText(status) {
            return statusMap[status]?.text ?? status;
        },
        statusType(status) {
            return statusMap[status]?.type ?? 'info';
        },
        notReady(name) {
            ElMessage.info(`${name}暂未实现`);
        },
    },
};
</script>

<style scoped>
.filter-input {
    width: 260px;
}
.filter-select {
    width: 140px;
}
</style>
