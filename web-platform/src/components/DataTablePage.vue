<template>
    <div class="list-page">
        <div class="page-head">
            <div>
                <h2 class="page-title">{{ title }}</h2>
                <p v-if="description" class="page-description">{{ description }}</p>
            </div>
            <div class="page-actions">
                <slot name="toolbar" />
            </div>
        </div>

        <div class="filter-card">
            <div class="filter-fields">
                <slot name="filters" />
            </div>
            <div class="filter-actions">
                <el-button @click="$emit('reset')">重置</el-button>
                <el-button type="primary" @click="$emit('search')">查询</el-button>
            </div>
        </div>

        <div class="table-card">
            <el-table
                ref="table"
                :data="items"
                :row-key="rowKey"
                v-loading="loading"
                @selection-change="onSelectionChange"
            >
                <slot />
                <template #empty>
                    <div class="empty-state">暂无数据</div>
                </template>
            </el-table>

            <div class="table-footer">
                <span class="selection-info">已选 {{ selected.length }} 项</span>
                <div class="pager">
                    <el-pagination
                        background
                        layout="total, sizes, prev, pager, next, jumper"
                        :total="total"
                        :page-sizes="pageSizes"
                        v-model:current-page="pageProxy"
                        v-model:page-size="pageSizeProxy"
                    />
                    <el-button size="small" @click="$emit('refresh')">刷新</el-button>
                </div>
            </div>
        </div>
    </div>
</template>

<script>
export default {
    name: 'DataTablePage',
    props: {
        title: { type: String, required: true },
        description: { type: String, default: '' },
        items: { type: Array, default: () => [] },
        loading: { type: Boolean, default: false },
        selected: { type: Array, default: () => [] },
        total: { type: Number, default: 0 },
        page: { type: Number, default: 1 },
        pageSize: { type: Number, default: 20 },
        pageSizes: { type: Array, default: () => [10, 20, 50, 100] },
        rowKey: { type: String, default: 'id' },
    },
    emits: [
        'search',
        'reset',
        'refresh',
        'update:selected',
        'update:page',
        'update:pageSize',
    ],
    computed: {
        pageProxy: {
            get() {
                return this.page;
            },
            set(value) {
                this.$emit('update:page', value);
            },
        },
        pageSizeProxy: {
            get() {
                return this.pageSize;
            },
            set(value) {
                this.$emit('update:pageSize', value);
            },
        },
    },
    methods: {
        onSelectionChange(rows) {
            this.$emit('update:selected', rows);
        },
        clearSelection() {
            this.$refs.table?.clearSelection();
        },
    },
};
</script>

<style scoped>
.list-page {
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
.page-actions {
    display: flex;
    gap: 8px;
}
.filter-card {
    display: flex;
    align-items: flex-end;
    justify-content: space-between;
    gap: 16px;
    padding: 16px 20px;
    background: #ffffff;
    border-radius: 10px;
    box-shadow: 0 1px 4px rgba(31, 45, 61, 0.06);
}
.filter-fields {
    display: flex;
    flex-wrap: wrap;
    gap: 12px;
}
.filter-actions {
    display: flex;
    gap: 8px;
}
.table-card {
    position: relative;
    padding: 4px 20px 16px;
    background: #ffffff;
    border-radius: 10px;
    box-shadow: 0 1px 4px rgba(31, 45, 61, 0.06);
}
.empty-state {
    padding: 40px 0;
    text-align: center;
    color: #a8abb2;
    font-size: 13px;
}
.table-footer {
    display: flex;
    align-items: center;
    justify-content: space-between;
    padding-top: 16px;
}
.selection-info {
    font-size: 12px;
    color: #909399;
}
.pager {
    display: flex;
    gap: 8px;
}
</style>
