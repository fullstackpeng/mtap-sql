<template>
    <div class="dashboard" v-loading="loading">
        <div class="page-head">
            <div>
                <h2>运营概览</h2>
                <p>平台租户、订阅、IoT 设备接入与待处理事项统计。</p>
            </div>
            <el-button :loading="loading" @click="load">刷新</el-button>
        </div>

        <div class="stat-grid">
            <div v-for="item in stats" :key="item.label" class="stat-card">
                <div class="stat-label">{{ item.label }}</div>
                <div class="stat-value">{{ item.value }}</div>
                <div class="stat-foot">
                    <span>{{ item.hint }}</span>
                </div>
                <div class="stat-icon" :style="{ background: item.color }">
                    <AppIcon :name="item.icon" />
                </div>
            </div>
        </div>

        <section class="panel trend-panel">
            <div class="panel-head">
                <div>
                    <div class="panel-title">近 7 天趋势</div>
                    <div class="panel-sub">平台每日新增租户与新增订阅数量</div>
                </div>
                <div class="head-right">
                    <span class="legend-dot blue" />新增租户
                    <span class="legend-dot teal" />新增订阅
                </div>
            </div>
            <div class="chart-wrap">
                <svg viewBox="0 0 900 240" preserveAspectRatio="none" class="trend-svg">
                    <defs>
                        <linearGradient id="platformTenantArea" x1="0" y1="0" x2="0" y2="1">
                            <stop offset="0%" stop-color="#409EFF" stop-opacity="0.36" />
                            <stop offset="100%" stop-color="#409EFF" stop-opacity="0.02" />
                        </linearGradient>
                        <linearGradient id="platformSubArea" x1="0" y1="0" x2="0" y2="1">
                            <stop offset="0%" stop-color="#18b6a6" stop-opacity="0.3" />
                            <stop offset="100%" stop-color="#18b6a6" stop-opacity="0.02" />
                        </linearGradient>
                    </defs>
                    <g class="grid-lines">
                        <line v-for="y in [30, 80, 130, 180, 220]" :key="y" x1="40" :y1="y" x2="900" :y2="y" />
                        <line v-for="x in [180, 320, 460, 600, 740, 880]" :key="x" :x1="x" y1="30" :x2="x" y2="220" />
                    </g>
                    <g class="y-labels">
                        <text x="4" y="34">{{ chartMax }}</text>
                        <text x="4" y="134">{{ Math.ceil(chartMax / 2) }}</text>
                        <text x="14" y="224">0</text>
                    </g>
                    <polygon :points="tenantAreaPoints" fill="url(#platformTenantArea)" />
                    <polygon :points="subscriptionAreaPoints" fill="url(#platformSubArea)" />
                    <polyline :points="tenantLinePoints" class="line-blue" />
                    <polyline :points="subscriptionLinePoints" class="line-teal" />
                </svg>
                <div class="x-axis">
                    <span v-for="item in trend" :key="item.date">{{ item.label }}</span>
                </div>
            </div>
        </section>

        <div class="bottom-grid">
            <section class="panel list-panel">
                <div class="panel-head">
                    <div class="panel-title">最近创建租户</div>
                    <el-button link type="primary" @click="$router.push('/platform/tenants')">查看全部</el-button>
                </div>
                <el-table :data="recentTenants" size="small" empty-text="暂无租户数据">
                    <el-table-column prop="name" label="租户" min-width="130" />
                    <el-table-column prop="code" label="编码" min-width="130" />
                    <el-table-column label="当前套餐" min-width="110">
                        <template #default="{ row }">{{ row.plan_name || '-' }}</template>
                    </el-table-column>
                    <el-table-column label="状态" width="90">
                        <template #default="{ row }">
                            <el-tag :type="tenantStatusType(row.status)" size="small">
                                {{ tenantStatusText(row.status) }}
                            </el-tag>
                        </template>
                    </el-table-column>
                </el-table>
            </section>

            <section class="panel list-panel">
                <div class="panel-head">
                    <div class="panel-title">最近操作事件</div>
                    <el-button link type="primary" @click="$router.push('/audit')">查看审计</el-button>
                </div>
                <el-table :data="recentEvents" size="small" empty-text="暂无操作事件">
                    <el-table-column label="时间" width="150">
                        <template #default="{ row }">{{ formatDateTime(row.created_at) }}</template>
                    </el-table-column>
                    <el-table-column prop="actor_name" label="操作者" min-width="100" />
                    <el-table-column prop="event_type" label="事件" min-width="150" show-overflow-tooltip />
                    <el-table-column label="结果" width="80">
                        <template #default="{ row }">
                            <el-tag :type="outcomeType(row.outcome)" size="small">
                                {{ outcomeText(row.outcome) }}
                            </el-tag>
                        </template>
                    </el-table-column>
                </el-table>
            </section>
        </div>
    </div>
</template>

<script>
import { ElMessage } from 'element-plus';
import AppIcon from '@/components/AppIcon.vue';
import { getPlatformOverview } from '@/api/overview';
import { formatDateTime } from '@/utils/format.js';

function emptyOverview() {
    return { stats: {}, trend: [], recent_tenants: [], recent_events: [] };
}

export default {
    name: 'PlatformHome',
    components: { AppIcon },
    data() {
        return {
            loading: false,
            overview: emptyOverview(),
        };
    },
    computed: {
        stats() {
            const s = this.overview.stats ?? {};
            const pending =
                Number(s.tenants_pending ?? 0) +
                Number(s.subscriptions_expiring_7d ?? 0) +
                Number(s.outbox_dead ?? 0);
            return [
                {
                    label: '租户总数',
                    value: s.tenants_total ?? '0',
                    hint: `活跃 ${s.tenants_active ?? 0} · 待开通 ${s.tenants_pending ?? 0} · 本月新增 ${s.tenants_new_this_month ?? 0}`,
                    icon: 'wms',
                    color: '#409EFF',
                },
                {
                    label: '有效订阅',
                    value: s.subscriptions_active ?? '0',
                    hint: `订阅总数 ${s.subscriptions_total ?? 0} · 7 天内到期 ${s.subscriptions_expiring_7d ?? 0}`,
                    icon: 'dashboard',
                    color: '#18b6a6',
                },
                {
                    label: 'IoT 网关在线',
                    value: `${s.iot_gateways_online ?? 0} / ${s.iot_gateways ?? 0}`,
                    hint: `设备 ${s.iot_devices ?? 0} · 端点在线 ${s.iot_endpoints_online ?? 0}/${s.iot_endpoints ?? 0} · 点位 ${s.iot_points ?? 0}`,
                    icon: 'rfid',
                    color: '#a86bff',
                },
                {
                    label: '待处理事项',
                    value: String(pending),
                    hint: `待开通租户 ${s.tenants_pending ?? 0} · 7 天内到期 ${s.subscriptions_expiring_7d ?? 0} · Outbox 死信 ${s.outbox_dead ?? 0}`,
                    icon: 'bell',
                    color: '#e6a23c',
                },
            ];
        },
        trend() {
            return this.overview.trend ?? [];
        },
        recentTenants() {
            return this.overview.recent_tenants ?? [];
        },
        recentEvents() {
            return this.overview.recent_events ?? [];
        },
        seriesScale() {
            const values = this.trend.flatMap((item) => [
                Number(item.new_tenants ?? 0),
                Number(item.new_subscriptions ?? 0),
            ]);
            return Math.max(1, ...values);
        },
        chartMax() {
            return Math.max(1, Math.ceil(this.seriesScale / 5) * 5);
        },
        chartPoints() {
            const items = this.trend;
            const count = items.length;
            const x = (index) => (count <= 1 ? 460 : 40 + (index * 840) / (count - 1));
            const y = (value) => 220 - (Number(value ?? 0) / this.chartMax) * 185;
            const build = (key) => {
                const points = items.map((item, index) => ({
                    x: Number(x(index).toFixed(1)),
                    y: Number(y(item[key]).toFixed(1)),
                }));
                if (!points.length) return { line: '40,220 880,220', area: '40,220 880,220' };
                const line = points.map((p) => `${p.x},${p.y}`).join(' ');
                const area = `${points[0].x},220 ${line} ${points[points.length - 1].x},220`;
                return { line, area };
            };
            return {
                tenant: build('new_tenants'),
                subscription: build('new_subscriptions'),
            };
        },
        tenantLinePoints() {
            return this.chartPoints.tenant.line;
        },
        tenantAreaPoints() {
            return this.chartPoints.tenant.area;
        },
        subscriptionLinePoints() {
            return this.chartPoints.subscription.line;
        },
        subscriptionAreaPoints() {
            return this.chartPoints.subscription.area;
        },
    },
    mounted() {
        this.load();
    },
    methods: {
        formatDateTime,
        tenantStatusText(status) {
            return (
                { pending: '待开通', active: '活跃', suspended: '已暂停', closed: '已关闭' }[status] ??
                status
            );
        },
        tenantStatusType(status) {
            return (
                { pending: 'warning', active: 'success', suspended: 'warning', closed: 'info' }[
                    status
                ] ?? 'info'
            );
        },
        outcomeText(outcome) {
            return { success: '成功', failure: '失败', denied: '拒绝' }[outcome] ?? outcome ?? '-';
        },
        outcomeType(outcome) {
            return { success: 'success', failure: 'danger', denied: 'warning' }[outcome] ?? 'info';
        },
        async load() {
            this.loading = true;
            try {
                const response = await getPlatformOverview();
                const data = response.data.data;
                if (!data.ok) {
                    ElMessage.error(data.error ?? '运营概览加载失败');
                    return;
                }
                this.overview = data;
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '运营概览加载失败');
            } finally {
                this.loading = false;
            }
        },
    },
};
</script>

<style scoped>
.dashboard {
    display: flex;
    flex-direction: column;
    gap: 16px;
}
.page-head {
    display: flex;
    justify-content: space-between;
    align-items: flex-start;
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
.stat-grid {
    display: grid;
    grid-template-columns: repeat(4, minmax(0, 1fr));
    gap: 16px;
}
.stat-card {
    position: relative;
    min-height: 122px;
    padding: 20px;
    border-radius: 10px;
    background: #ffffff;
    box-shadow: 0 1px 4px rgba(31, 45, 61, 0.06);
}
.stat-label {
    font-size: 14px;
    font-weight: 600;
    color: #303133;
}
.stat-value {
    margin-top: 14px;
    font-size: 26px;
    font-weight: 700;
    color: #1f2d3d;
}
.stat-foot {
    margin-top: 10px;
    padding-right: 36px;
    font-size: 12px;
    color: #909399;
    line-height: 1.5;
}
.stat-icon {
    position: absolute;
    top: 18px;
    right: 18px;
    width: 30px;
    height: 30px;
    border-radius: 8px;
    display: grid;
    place-items: center;
    color: #ffffff;
}
.stat-icon :deep(.app-icon) {
    width: 16px;
    height: 16px;
}
.panel {
    background: #ffffff;
    border-radius: 10px;
    box-shadow: 0 1px 4px rgba(31, 45, 61, 0.06);
}
.panel-head {
    display: flex;
    align-items: center;
    justify-content: space-between;
    padding: 16px 20px 0;
}
.panel-title {
    font-size: 14px;
    font-weight: 600;
    color: #303133;
}
.panel-sub {
    margin-top: 4px;
    font-size: 12px;
    color: #909399;
}
.head-right {
    display: flex;
    align-items: center;
    gap: 8px;
    font-size: 12px;
    color: #909399;
}
.legend-dot {
    width: 8px;
    height: 8px;
    border-radius: 50%;
}
.legend-dot.blue { background: #409EFF; }
.legend-dot.teal { background: #18b6a6; }
.chart-wrap {
    padding: 0 16px 10px;
}
.trend-svg {
    width: 100%;
    height: 240px;
}
.grid-lines line {
    stroke: #eef0f5;
    stroke-width: 1;
}
.y-labels text {
    fill: #909399;
    font-size: 10px;
}
.line-blue,
.line-teal {
    fill: none;
    stroke-width: 2.5;
    stroke-linejoin: round;
}
.line-blue { stroke: #409EFF; }
.line-teal { stroke: #18b6a6; }
.x-axis {
    display: flex;
    justify-content: space-between;
    padding: 0 8px 0 40px;
    font-size: 10px;
    color: #a8abb2;
}
.bottom-grid {
    display: grid;
    grid-template-columns: 1fr 1fr;
    gap: 16px;
}
.list-panel {
    padding-bottom: 8px;
}
.list-panel .el-table {
    margin-top: 12px;
}

@media (max-width: 1200px) {
    .stat-grid { grid-template-columns: repeat(2, minmax(0, 1fr)); }
    .bottom-grid { grid-template-columns: 1fr; }
}
</style>
