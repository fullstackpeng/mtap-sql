<template>
    <div>
        <el-card>
            <template #header>
                <div class="card-header">
                    <span>审计日志</span>
                    <el-button size="small" @click="load">刷新</el-button>
                </div>
            </template>
            <div class="filters">
                <el-date-picker
                    v-model="range"
                    type="datetimerange"
                    range-separator="至"
                    start-placeholder="开始时间"
                    end-placeholder="结束时间"
                    value-format="YYYY-MM-DDTHH:mm:ssZ"
                    class="date-range"
                />
                <el-select v-model="filters.event_type" placeholder="事件类型" clearable filterable class="event-select">
                    <el-option v-for="t in eventTypes" :key="t" :label="t" :value="t" />
                </el-select>
                <el-select v-model="filters.outcome" placeholder="结果" clearable class="outcome-select">
                    <el-option label="成功" value="success" />
                    <el-option label="失败" value="failure" />
                    <el-option label="拒绝" value="denied" />
                </el-select>
                <el-button type="primary" @click="search">查询</el-button>
                <el-button @click="reset">重置</el-button>
            </div>
            <el-table :data="items" v-loading="loading" row-key="key" size="small">
                <el-table-column label="时间" width="170">
                    <template #default="{ row }">{{ row.created_at }}</template>
                </el-table-column>
                <el-table-column prop="event_type" label="事件" min-width="190" />
                <el-table-column label="来源" width="150">
                    <template #default="{ row }">
                        <el-tag size="small" type="info">{{ row.source_code }}</el-tag>
                    </template>
                </el-table-column>
                <el-table-column label="结果" width="90">
                    <template #default="{ row }">
                        <el-tag :type="outcomeType(row.outcome)" size="small">{{ outcomeText(row.outcome) }}</el-tag>
                    </template>
                </el-table-column>
                <el-table-column prop="actor_user_id" label="操作者" width="110">
                    <template #default="{ row }">{{ row.actor_user_id ?? '-' }}</template>
                </el-table-column>
                <el-table-column prop="target_type" label="目标类型" width="130">
                    <template #default="{ row }">{{ row.target_type ?? '-' }}</template>
                </el-table-column>
                <el-table-column label="操作" width="80" fixed="right">
                    <template #default="{ row }">
                        <el-button link type="primary" @click="openDetail(row)">详情</el-button>
                    </template>
                </el-table-column>
                <template #empty><div class="empty-state">暂无审计事件</div></template>
            </el-table>
            <div class="footer">
                <el-button :disabled="cursorStack.length === 0" @click="prevPage">上一页</el-button>
                <span class="page-info">第 {{ page }} 页 · 共 {{ total }} 条</span>
                <el-button :disabled="items.length < limit" @click="nextPage">下一页</el-button>
                <span class="hint">默认最近 7 天，单次最多 31 天</span>
            </div>
        </el-card>

        <el-drawer v-model="detailVisible" title="审计事件详情" size="480px">
            <el-descriptions v-if="current" :column="1" border>
                <el-descriptions-item label="事件编码">{{ current.event_type }}</el-descriptions-item>
                <el-descriptions-item label="来源">{{ current.source_code }} / {{ current.source_id }}</el-descriptions-item>
                <el-descriptions-item label="时间">{{ current.created_at }}</el-descriptions-item>
                <el-descriptions-item label="结果">{{ current.outcome }}</el-descriptions-item>
                <el-descriptions-item label="操作者">{{ current.actor_user_id ?? '-' }}</el-descriptions-item>
                <el-descriptions-item label="请求 ID">{{ current.request_id ?? '-' }}</el-descriptions-item>
                <el-descriptions-item label="原因码">{{ current.reason_code ?? '-' }}</el-descriptions-item>
            </el-descriptions>
            <div class="detail-json">
                <div class="detail-title">详情数据</div>
                <pre>{{ detailJson }}</pre>
            </div>
        </el-drawer>
    </div>
</template>

<script>
import { ElMessage } from 'element-plus';
import { listAuditEvents } from '@/api/audit.js';

const outcomeMap = {
    success: { text: '成功', type: 'success' },
    failure: { text: '失败', type: 'danger' },
    denied: { text: '拒绝', type: 'warning' },
};

export default {
    name: 'AuditLog',
    data() {
        return {
            items: [],
            total: '0',
            page: 1,
            limit: 50,
            loading: false,
            range: [],
            filters: { event_type: '', outcome: '' },
            eventTypes: [],
            detailVisible: false,
            current: null,
            cursor: null,
            cursorStack: [],
        };
    },
    computed: {
        detailJson() {
            return this.current?.details ? JSON.stringify(this.current.details, null, 2) : '{}';
        },
    },
    mounted() {
        this.load();
    },
    methods: {
        outcomeText(v) {
            return outcomeMap[v]?.text ?? v;
        },
        outcomeType(v) {
            return outcomeMap[v]?.type ?? 'info';
        },
        async load() {
            this.loading = true;
            try {
                const params = { limit: this.limit };
                if (this.filters.event_type) params.event_type = this.filters.event_type;
                if (this.filters.outcome) params.outcome = this.filters.outcome;
                if (this.range?.length === 2) {
                    params.from = this.range[0];
                    params.to = this.range[1];
                }
                if (this.cursor) {
                    params.cursor_created = this.cursor.created_at;
                    params.cursor_source = this.cursor.source_code;
                    params.cursor_id = this.cursor.source_id;
                }
                const response = await listAuditEvents(params);
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '加载失败');
                    return;
                }
                this.items = (result.items ?? []).map((item, i) => ({
                    ...item,
                    key: `${item.source_code}-${item.source_id}-${i}`,
                }));
                this.total = result.total ?? '0';
                this.eventTypes = [...new Set(this.items.map((x) => x.event_type))].sort();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '加载失败');
            } finally {
                this.loading = false;
            }
        },
        search() {
            this.cursor = null;
            this.cursorStack = [];
            this.page = 1;
            this.load();
        },
        reset() {
            this.range = [];
            this.filters = { event_type: '', outcome: '' };
            this.search();
        },
        nextPage() {
            if (this.items.length === 0) return;
            const last = this.items[this.items.length - 1];
            this.cursorStack.push(this.cursor);
            this.cursor = {
                created_at: last.created_at,
                source_code: last.source_code,
                source_id: last.source_id,
            };
            this.page += 1;
            this.load();
        },
        prevPage() {
            if (this.cursorStack.length === 0) return;
            this.cursor = this.cursorStack.pop();
            this.page -= 1;
            this.load();
        },
        openDetail(row) {
            this.current = row;
            this.detailVisible = true;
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
.filters {
    display: flex;
    gap: 8px;
    flex-wrap: wrap;
    margin-bottom: 14px;
}
.date-range {
    width: 360px;
}
.event-select {
    width: 180px;
}
.outcome-select {
    width: 110px;
}
.footer {
    display: flex;
    align-items: center;
    gap: 10px;
    margin-top: 12px;
}
.page-info {
    font-size: 13px;
    color: #303133;
}
.hint {
    margin-left: auto;
    font-size: 12px;
    color: #909399;
}
.empty-state {
    padding: 40px 0;
    color: #a8abb2;
    text-align: center;
}
.detail-title {
    margin: 16px 0 6px;
    font-size: 13px;
    font-weight: 600;
}
.detail-json pre {
    max-height: 360px;
    overflow: auto;
    padding: 10px;
    background: #f5f7fa;
    font-size: 12px;
    white-space: pre-wrap;
    word-break: break-all;
}
</style>
