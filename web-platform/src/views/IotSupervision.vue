<template>
    <div class="iot-page">
        <div class="page-head">
            <div>
                <h2>IoT 网关监管</h2>
                <p>查看各租户本地 Agent 的注册、在线、Node-RED 连接与配置同步状态，只读监管。</p>
            </div>
            <el-button @click="load">刷新</el-button>
        </div>

        <div class="summary-grid">
            <el-card shadow="never">
                <div class="summary-label">网关总数</div>
                <div class="summary-value">{{ summary.gateways ?? 0 }}</div>
            </el-card>
            <el-card shadow="never">
                <div class="summary-label">已注册</div>
                <div class="summary-value">{{ summary.registered ?? 0 }}</div>
            </el-card>
            <el-card shadow="never">
                <div class="summary-label">在线网关</div>
                <div class="summary-value online">{{ summary.online ?? 0 }}</div>
            </el-card>
            <el-card shadow="never">
                <div class="summary-label">设备 / 端点 / 数据点</div>
                <div class="summary-value">
                    {{ summary.devices ?? 0 }} / {{ summary.endpoints ?? 0 }} / {{ summary.points ?? 0 }}
                </div>
            </el-card>
        </div>

        <div class="toolbar">
            <el-input
                v-model="keyword"
                placeholder="租户 / 网关编码 / 名称"
                clearable
                class="keyword-input"
                @keyup.enter="search"
                @clear="search"
            />
            <el-button type="primary" @click="search">查询</el-button>
        </div>

        <el-table :data="items" v-loading="loading" size="small">
            <el-table-column label="租户" min-width="150">
                <template #default="{ row }">{{ row.tenant_name }}（{{ row.tenant_code }}）</template>
            </el-table-column>
            <el-table-column label="网关" min-width="160">
                <template #default="{ row }">{{ row.name }}（{{ row.code }}）</template>
            </el-table-column>
            <el-table-column label="状态" width="100">
                <template #default="{ row }">
                    <el-tag v-if="!row.is_enabled" type="info" size="small">已停用</el-tag>
                    <el-tag v-else-if="!row.registered" type="warning" size="small">待注册</el-tag>
                    <el-tag v-else-if="row.online" type="success" size="small">在线</el-tag>
                    <el-tag v-else type="danger" size="small">离线</el-tag>
                </template>
            </el-table-column>
            <el-table-column label="Agent / Node-RED" min-width="170">
                <template #default="{ row }">
                    <div>Agent {{ row.agent_version || '-' }}</div>
                    <div class="sub-text">NR {{ row.node_red_version || '-' }} · {{ row.node_red_status || '-' }}</div>
                </template>
            </el-table-column>
            <el-table-column label="配置版本" width="120">
                <template #default="{ row }">
                    {{ row.applied_config_version }} / {{ row.desired_config_version }}
                </template>
            </el-table-column>
            <el-table-column label="同步状态" width="110">
                <template #default="{ row }">
                    <el-tag :type="syncTagType(row.last_sync_status)" size="small">
                        {{ syncLabel(row.last_sync_status) }}
                    </el-tag>
                </template>
            </el-table-column>
            <el-table-column label="设备/端点/点位" width="130">
                <template #default="{ row }">
                    {{ row.device_count }} / {{ row.endpoint_count }} / {{ row.point_count }}
                </template>
            </el-table-column>
            <el-table-column label="最后心跳" min-width="160">
                <template #default="{ row }">{{ formatDateTime(row.last_seen_at) || '-' }}</template>
            </el-table-column>
            <el-table-column label="同步错误" min-width="180" show-overflow-tooltip>
                <template #default="{ row }">{{ row.last_sync_error || '-' }}</template>
            </el-table-column>
        </el-table>

        <div class="pager">
            <el-pagination
                background
                layout="total, prev, pager, next"
                :total="Number(total)"
                :current-page="page"
                :page-size="pageSize"
                @current-change="onPageChange"
            />
        </div>
    </div>
</template>

<script>
import { ElMessage } from 'element-plus';
import { listIotGateways } from '@/api/iot';
import { formatDateTime } from '@/utils/format.js';

export default {
    name: 'PlatformIotSupervision',
    data() {
        return {
            items: [],
            summary: {},
            total: '0',
            page: 1,
            pageSize: 50,
            keyword: '',
            loading: false,
        };
    },
    mounted() {
        this.load();
    },
    methods: {
        formatDateTime,
        syncLabel(status) {
            return { pending: '待同步', applied: '已应用', failed: '同步失败' }[status] ?? status ?? '-';
        },
        syncTagType(status) {
            return { pending: 'warning', applied: 'success', failed: 'danger' }[status] ?? 'info';
        },
        async load() {
            this.loading = true;
            try {
                const response = await listIotGateways({
                    limit: this.pageSize,
                    offset: (this.page - 1) * this.pageSize,
                    keyword: this.keyword || undefined,
                });
                const data = response.data.data;
                if (!data.ok) {
                    ElMessage.error(data.error ?? '加载失败');
                    return;
                }
                this.items = data.items ?? [];
                this.total = data.total ?? '0';
                this.summary = data.summary ?? {};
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
        onPageChange(page) {
            this.page = page;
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
.summary-grid { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 12px; }
.summary-label { font-size: 12px; color: #909399; }
.summary-value { margin-top: 6px; font-size: 22px; font-weight: 600; color: #1f2d3d; }
.summary-value.online { color: #67c23a; }
.toolbar { display: flex; gap: 8px; align-items: center; }
.keyword-input { width: 280px; }
.sub-text { margin-top: 2px; font-size: 12px; color: #909399; }
.pager { display: flex; justify-content: flex-end; }
</style>
