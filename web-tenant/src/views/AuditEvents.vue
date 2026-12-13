<template>
    <div class="audit-page">
        <div class="page-head">
            <div>
                <h2>审计事件</h2>
                <p>查看本租户的组织、授权与订阅事件；默认最近 7 天，最多查询 31 天。</p>
            </div>
            <el-button @click="reset">刷新</el-button>
        </div>

        <el-card shadow="never">
            <div class="filters">
                <el-date-picker
                    v-model="range"
                    type="datetimerange"
                    range-separator="至"
                    start-placeholder="开始时间"
                    end-placeholder="结束时间"
                    @change="reset"
                />
                <el-select v-model="outcome" placeholder="全部结果" clearable class="filter-select" @change="reset">
                    <el-option label="成功" value="success" />
                    <el-option label="失败" value="failure" />
                    <el-option label="拒绝" value="denied" />
                </el-select>
                <el-input
                    v-model="eventType"
                    placeholder="事件编码，如 invitation.accept"
                    clearable
                    class="filter-input"
                    @keyup.enter="reset"
                />
                <el-button type="primary" @click="reset">查询</el-button>
            </div>

            <el-table :data="items" v-loading="loading" size="small">
                <el-table-column label="时间" min-width="170">
                    <template #default="{ row }">{{ formatDateTime(row.created_at) }}</template>
                </el-table-column>
                <el-table-column prop="source_code" label="来源" min-width="190" />
                <el-table-column prop="event_type" label="事件" min-width="180" />
                <el-table-column label="结果" width="90">
                    <template #default="{ row }">
                        <el-tag :type="row.outcome === 'success' ? 'success' : 'danger'" size="small">
                            {{ row.outcome }}
                        </el-tag>
                    </template>
                </el-table-column>
                <el-table-column label="操作者" min-width="120">
                    <template #default="{ row }">
                        {{ row.actor_member_id || row.actor_user_id || '-' }}
                    </template>
                </el-table-column>
                <el-table-column label="目标" min-width="140">
                    <template #default="{ row }">
                        {{ row.target_type || '-' }} {{ row.target_id || '' }}
                    </template>
                </el-table-column>
                <el-table-column label="请求" min-width="180">
                    <template #default="{ row }">{{ row.request_id || '-' }}</template>
                </el-table-column>
                <el-table-column label="操作" width="90" fixed="right">
                    <template #default="{ row }">
                        <el-button link type="primary" @click="openDetail(row)">详情</el-button>
                    </template>
                </el-table-column>
            </el-table>

            <div class="footer">
                <span class="muted">当前显示 {{ items.length }} 条</span>
                <el-button v-if="hasMore" :loading="loading" @click="loadMore">加载更多</el-button>
            </div>
        </el-card>

        <el-drawer v-model="detailVisible" title="事件详情" size="520px">
            <pre class="detail-json">{{ detailText }}</pre>
        </el-drawer>
    </div>
</template>

<script>
import { ElMessage } from 'element-plus';
import { listAuditEvents } from '@/api/tenant';
import { useAuthStore } from '@/stores/auth.js';
import { formatDateTime } from '@/utils/format.js';

const DAY = 24 * 60 * 60 * 1000;

export default {
    name: 'TenantAuditEvents',
    data() {
        return {
            auth: useAuthStore(),
            items: [],
            loading: false,
            range: [new Date(Date.now() - 7 * DAY), new Date()],
            outcome: '',
            eventType: '',
            cursor: null,
            hasMore: false,
            detailVisible: false,
            detailText: '',
        };
    },
    mounted() {
        this.load();
    },
    methods: {
        formatDateTime,
        tenantId() {
            return this.auth.currentTenant?.tenant_id ?? this.auth.tenants?.[0]?.id ?? null;
        },
        params(cursor = null) {
            const [from, to] = this.range ?? [];
            return {
                from: from ? new Date(from).toISOString() : undefined,
                to: to ? new Date(to).toISOString() : undefined,
                outcome: this.outcome || undefined,
                event_type: this.eventType.trim() || undefined,
                limit: 50,
                ...(cursor ?? {}),
            };
        },
        async load() {
            const tenantId = this.tenantId();
            if (!tenantId) return;
            this.loading = true;
            try {
                const response = await listAuditEvents(tenantId, this.params());
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '审计查询失败');
                    return;
                }
                this.items = result.items ?? [];
                this.cursor = this.nextCursor(this.items);
                this.hasMore = this.items.length === 50;
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '审计查询失败');
            } finally {
                this.loading = false;
            }
        },
        async loadMore() {
            if (!this.cursor || this.loading) return;
            this.loading = true;
            try {
                const response = await listAuditEvents(this.tenantId(), this.params(this.cursor));
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '审计查询失败');
                    return;
                }
                const next = result.items ?? [];
                this.items = [...this.items, ...next];
                this.cursor = this.nextCursor(next);
                this.hasMore = next.length === 50;
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '审计查询失败');
            } finally {
                this.loading = false;
            }
        },
        nextCursor(items) {
            const last = items[items.length - 1];
            if (!last) return null;
            return {
                cursor_created: last.created_at,
                cursor_source: last.source_code,
                cursor_id: last.source_id,
            };
        },
        reset() {
            this.cursor = null;
            this.load();
        },
        openDetail(row) {
            this.detailText = JSON.stringify(row, null, 2);
            this.detailVisible = true;
        },
    },
};
</script>

<style scoped>
.audit-page {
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
.filter-select {
    width: 130px;
}
.filter-input {
    width: 260px;
}
.footer {
    display: flex;
    align-items: center;
    justify-content: space-between;
    margin-top: 12px;
}
.muted {
    font-size: 12px;
    color: #909399;
}
.detail-json {
    margin: 0;
    white-space: pre-wrap;
    word-break: break-all;
    font-size: 12px;
    color: var(--app-text-secondary, #606266);
}
</style>
