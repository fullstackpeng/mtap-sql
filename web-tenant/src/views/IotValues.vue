<template>
    <div class="iot-page">
        <div class="page-head">
            <div>
                <h2>数据监控</h2>
                <p>展示各数据点的最新值、质量与采集时间；数据由租户本地 Agent 统一代理上报。</p>
            </div>
            <el-button @click="load">刷新</el-button>
        </div>

        <el-table :data="items" v-loading="loading" size="small">
            <el-table-column prop="gateway_code" label="网关" min-width="120" />
            <el-table-column label="设备" min-width="150">
                <template #default="{ row }">{{ row.device_name }}（{{ row.device_code }}）</template>
            </el-table-column>
            <el-table-column label="协议端点" min-width="160">
                <template #default="{ row }">
                    <template v-if="row.point_kind === 'virtual'">
                        <el-tag type="warning" size="small">计算点位</el-tag>
                        <span class="endpoint-text">{{ row.rule_type === 'window_aggregate' ? '窗口聚合' : '表达式' }}</span>
                    </template>
                    <template v-else>
                        <el-tag :type="row.protocol === 's7' ? 'primary' : 'success'" size="small">
                            {{ row.protocol === 's7' ? 'S7' : 'Modbus TCP' }}
                        </el-tag>
                        <span class="endpoint-text">{{ row.endpoint_code }}</span>
                        <el-tag
                            :type="endpointStatusTag(row.endpoint_status)"
                            size="small"
                            class="endpoint-status"
                        >
                            {{ endpointStatusLabel(row.endpoint_status) }}
                        </el-tag>
                    </template>
                </template>
            </el-table-column>
            <el-table-column label="数据点" min-width="150">
                <template #default="{ row }">{{ row.point_name }}（{{ row.point_code }}）</template>
            </el-table-column>
            <el-table-column label="地址" min-width="110">
                <template #default="{ row }">{{ row.address || '-' }}</template>
            </el-table-column>
            <el-table-column label="最新值" min-width="140">
                <template #default="{ row }">
                    <template v-if="row.has_value">
                        <span class="value-text">{{ formatValue(row.value) }}</span>
                        <span v-if="row.unit" class="unit-text">{{ row.unit }}</span>
                    </template>
                    <span v-else class="muted">暂无数据</span>
                </template>
            </el-table-column>
            <el-table-column label="质量" width="90">
                <template #default="{ row }">
                    <el-tag v-if="row.has_value" :type="qualityTag(row.quality)" size="small">
                        {{ qualityLabel(row.quality) }}
                    </el-tag>
                    <span v-else class="muted">-</span>
                </template>
            </el-table-column>
            <el-table-column label="采集时间" min-width="160">
                <template #default="{ row }">{{ formatDateTime(row.collected_at) || '-' }}</template>
            </el-table-column>
            <el-table-column label="接收时间" min-width="160">
                <template #default="{ row }">{{ formatDateTime(row.received_at) || '-' }}</template>
            </el-table-column>
            <el-table-column label="启用" width="70">
                <template #default="{ row }">
                    <el-tag :type="row.is_enabled ? 'success' : 'info'" size="small">
                        {{ row.is_enabled ? '启用' : '停用' }}
                    </el-tag>
                </template>
            </el-table-column>
        </el-table>

        <div class="pager">
            <el-pagination
                background
                layout="total, sizes, prev, pager, next"
                :total="Number(total)"
                :current-page="page"
                :page-size="pageSize"
                :page-sizes="[20, 50, 100, 200]"
                @current-change="onPageChange"
                @size-change="onSizeChange"
            />
        </div>
    </div>
</template>

<script>
import { ElMessage } from 'element-plus';
import { useAuthStore } from '@/stores/auth.js';
import { listValues } from '@/api/iot';
import { formatDateTime } from '@/utils/format.js';

export default {
    name: 'TenantIotValues',
    data() {
        return {
            auth: useAuthStore(),
            items: [],
            total: '0',
            page: 1,
            pageSize: 50,
            loading: false,
            timer: null,
        };
    },
    computed: {
        tenantId() {
            return this.auth.currentTenant?.tenant_id ?? this.auth.tenants?.[0]?.id ?? null;
        },
    },
    mounted() {
        this.load();
        this.timer = window.setInterval(() => this.load(true), 15000);
    },
    beforeUnmount() {
        if (this.timer) {
            window.clearInterval(this.timer);
            this.timer = null;
        }
    },
    methods: {
        formatDateTime,
        endpointStatusLabel(status) {
            return { online: '在线', offline: '离线', unknown: '未知' }[status] ?? '未知';
        },
        endpointStatusTag(status) {
            return { online: 'success', offline: 'danger', unknown: 'info' }[status] ?? 'info';
        },
        formatValue(value) {
            if (typeof value === 'boolean') return value ? 'true' : 'false';
            if (typeof value === 'number') return Number.isInteger(value) ? String(value) : String(Number(value.toFixed(6)));
            if (typeof value === 'string') return value;
            return JSON.stringify(value);
        },
        qualityLabel(quality) {
            return (
                { good: '正常', bad: '异常', stale: '过期', timeout: '超时' }[quality] ?? quality ?? '-'
            );
        },
        qualityTag(quality) {
            return (
                { good: 'success', bad: 'danger', stale: 'warning', timeout: 'danger' }[quality] ??
                'info'
            );
        },
        async load(silent = false) {
            if (!this.tenantId) return;
            if (!silent) this.loading = true;
            try {
                const response = await listValues(this.tenantId, {
                    limit: this.pageSize,
                    offset: (this.page - 1) * this.pageSize,
                });
                const data = response.data.data;
                if (!data.ok) {
                    if (!silent) ElMessage.error(data.error ?? '数据加载失败');
                    return;
                }
                this.items = data.items ?? [];
                this.total = data.total ?? '0';
            } catch (error) {
                if (!silent) ElMessage.error(error.response?.data?.code ?? '数据加载失败');
            } finally {
                this.loading = false;
            }
        },
        onPageChange(page) {
            this.page = page;
            this.load();
        },
        onSizeChange(size) {
            this.pageSize = size;
            this.page = 1;
            this.load();
        },
    },
};
</script>

<style scoped>
.iot-page { display: flex; flex-direction: column; gap: 16px; }
.page-head { display: flex; justify-content: space-between; align-items: flex-start; }
.page-head h2 { margin: 0; font-size: 20px; color: #1f2d3d; }
.page-head p { margin: 6px 0 0; font-size: 13px; color: #909399; }
.endpoint-text { margin-left: 6px; font-size: 12px; color: #606266; }
.endpoint-status { margin-left: 6px; }
.value-text { font-size: 14px; font-weight: 600; color: #1f2d3d; }
.unit-text { margin-left: 4px; font-size: 12px; color: #909399; }
.muted { color: #909399; font-size: 12px; }
.pager { display: flex; justify-content: flex-end; }
</style>
