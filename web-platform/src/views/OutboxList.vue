<template>
    <div class="outbox-page">
        <div class="page-head">
            <div>
                <h2>Outbox 队列</h2>
                <p>查看异步事件、尝试记录，并对死信事件进行人工重放。</p>
            </div>
            <el-button @click="load">刷新</el-button>
        </div>

        <el-card shadow="never">
            <div class="filters">
                <el-select v-model="status" placeholder="全部状态" clearable class="filter-select" @change="resetPage">
                    <el-option label="待处理" value="pending" />
                    <el-option label="处理中" value="processing" />
                    <el-option label="成功" value="succeeded" />
                    <el-option label="死信" value="dead" />
                </el-select>
                <el-input
                    v-model="eventType"
                    placeholder="事件类型，如 email.tenant_invitation"
                    clearable
                    class="filter-input"
                    @keyup.enter="resetPage"
                />
                <el-button type="primary" @click="resetPage">查询</el-button>
            </div>

            <el-alert
                v-if="stats && Number(stats.dead) > 0"
                type="error"
                :closable="false"
                show-icon
                class="dead-alert"
            >
                <template #title>
                    存在 {{ stats.dead }} 条死信事件，请检查 Outbox 队列。
                    <el-button link type="danger" @click="showDead">只看死信</el-button>
                </template>
            </el-alert>

            <div v-if="stats" class="stats-row">
                <el-tag type="warning" size="small">待处理 {{ stats.pending }}</el-tag>
                <el-tag type="primary" size="small">处理中 {{ stats.processing }}</el-tag>
                <el-tag type="success" size="small">成功 {{ stats.succeeded }}</el-tag>
                <el-tag type="danger" size="small">死信 {{ stats.dead }}</el-tag>
            </div>

            <el-table :data="items" v-loading="loading" size="small">
                <el-table-column label="创建时间" min-width="170">
                    <template #default="{ row }">{{ formatDateTime(row.created_at) }}</template>
                </el-table-column>
                <el-table-column prop="event_type" label="事件类型" min-width="190" />
                <el-table-column label="状态" width="100">
                    <template #default="{ row }">
                        <el-tag :type="statusTag(row.status)" size="small">{{ statusLabel(row.status) }}</el-tag>
                    </template>
                </el-table-column>
                <el-table-column label="尝试" width="90">
                    <template #default="{ row }">{{ row.attempt_count }} / {{ row.max_attempts }}</template>
                </el-table-column>
                <el-table-column label="最近错误" min-width="160">
                    <template #default="{ row }">{{ row.last_error_code || '-' }}</template>
                </el-table-column>
                <el-table-column label="可用时间" min-width="170">
                    <template #default="{ row }">{{ formatDateTime(row.available_at) }}</template>
                </el-table-column>
                <el-table-column label="操作" width="130" fixed="right">
                    <template #default="{ row }">
                        <el-button link type="primary" @click="openDetail(row)">详情</el-button>
                        <el-button v-if="row.status === 'dead'" link type="warning" @click="replay(row)">
                            重放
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
        </el-card>

        <el-drawer v-model="detailVisible" title="Outbox 事件详情" size="640px">
            <div v-if="detail" class="detail">
                <el-descriptions :column="2" border size="small">
                    <el-descriptions-item label="事件 ID">{{ detail.event.event_id }}</el-descriptions-item>
                    <el-descriptions-item label="事件类型">{{ detail.event.event_type }}</el-descriptions-item>
                    <el-descriptions-item label="状态">{{ statusLabel(detail.event.status) }}</el-descriptions-item>
                    <el-descriptions-item label="尝试次数">
                        {{ detail.event.attempt_count }} / {{ detail.event.max_attempts }}
                    </el-descriptions-item>
                    <el-descriptions-item label="错误">{{ detail.event.last_error_code || '-' }}</el-descriptions-item>
                    <el-descriptions-item label="创建时间">
                        {{ formatDateTime(detail.event.created_at) }}
                    </el-descriptions-item>
                </el-descriptions>

                <h4>Payload</h4>
                <pre class="json-block">{{ JSON.stringify(detail.event.payload, null, 2) }}</pre>

                <h4>尝试记录</h4>
                <el-table :data="detail.attempts" size="small">
                    <el-table-column prop="attempt_no" label="次数" width="70" />
                    <el-table-column prop="outcome" label="结果" width="100" />
                    <el-table-column prop="error_code" label="错误" min-width="130" />
                    <el-table-column label="开始时间" min-width="160">
                        <template #default="{ row }">{{ formatDateTime(row.started_at) }}</template>
                    </el-table-column>
                </el-table>

                <div v-if="detail.event.status === 'dead'" class="drawer-actions">
                    <el-button type="warning" @click="replay(detail.event)">人工重放</el-button>
                </div>
            </div>
        </el-drawer>
    </div>
</template>

<script>
import { ElMessage, ElMessageBox } from 'element-plus';
import {
    getOutboxEvent,
    getOutboxStats,
    listOutboxEvents,
    replayOutboxEvent,
} from '@/api/outbox';
import { formatDateTime } from '@/utils/format.js';

export default {
    name: 'OutboxList',
    data() {
        return {
            items: [],
            total: 0,
            page: 1,
            pageSize: 20,
            loading: false,
            status: '',
            eventType: '',
            detailVisible: false,
            detail: null,
            stats: null,
        };
    },
    mounted() {
        this.load();
        this.loadStats();
    },
    methods: {
        formatDateTime,
        statusLabel(status) {
            return {
                pending: '待处理',
                processing: '处理中',
                succeeded: '成功',
                dead: '死信',
            }[status] ?? status;
        },
        statusTag(status) {
            return {
                pending: 'warning',
                processing: 'primary',
                succeeded: 'success',
                dead: 'danger',
            }[status] ?? 'info';
        },
        async loadStats() {
            try {
                const response = await getOutboxStats();
                this.stats = response.data.data;
            } catch {
                this.stats = null;
            }
        },
        showDead() {
            this.status = 'dead';
            this.resetPage();
        },
        async load() {
            this.loading = true;
            try {
                const response = await listOutboxEvents({
                    limit: this.pageSize,
                    offset: (this.page - 1) * this.pageSize,
                    status: this.status || undefined,
                    event_type: this.eventType.trim() || undefined,
                });
                const result = response.data.data;
                this.items = result.items ?? [];
                this.total = Number(result.total ?? 0);
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? 'Outbox 加载失败');
            } finally {
                this.loading = false;
            }
            await this.loadStats();
        },
        resetPage() {
            this.page = 1;
            this.load();
        },
        onPage(page) {
            this.page = page;
            this.load();
        },
        async openDetail(row) {
            try {
                const response = await getOutboxEvent(row.event_id);
                this.detail = response.data.data;
                this.detailVisible = true;
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '事件详情加载失败');
            }
        },
        async replay(row) {
            let reason;
            try {
                const result = await ElMessageBox.prompt(
                    '请输入人工重放原因。重放会重新进入待处理队列。',
                    '重放 Outbox 事件',
                    {
                        inputPattern: /\S{3,300}/,
                        inputErrorMessage: '原因至少 3 个字符',
                    },
                );
                reason = result.value;
            } catch {
                return;
            }
            try {
                const response = await replayOutboxEvent(row.event_id, reason);
                if (!response.data.data.ok) {
                    ElMessage.error(response.data.data.error ?? '重放失败');
                    return;
                }
                ElMessage.success('事件已重新入队');
                this.detailVisible = false;
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '重放失败');
            }
        },
    },
};
</script>

<style scoped>
.outbox-page {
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
.filters {
    display: flex;
    flex-wrap: wrap;
    gap: 10px;
    margin-bottom: 14px;
}
.dead-alert {
    margin-bottom: 12px;
}
.stats-row {
    display: flex;
    gap: 8px;
    margin-bottom: 12px;
}
.filter-select {
    width: 140px;
}
.filter-input {
    width: 300px;
}
.pager {
    display: flex;
    justify-content: flex-end;
    margin-top: 12px;
}
.detail h4 {
    margin: 18px 0 8px;
    font-size: 14px;
    color: #303133;
}
.json-block {
    margin: 0;
    padding: 12px;
    max-height: 320px;
    overflow: auto;
    white-space: pre-wrap;
    word-break: break-all;
    border-radius: 6px;
    background: #f5f7fa;
    font-size: 12px;
    color: #606266;
}
.drawer-actions {
    margin-top: 18px;
}
</style>
