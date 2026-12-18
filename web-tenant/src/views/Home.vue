<template>
    <div class="dashboard" v-loading="loading">
        <section class="panel tenant-hero">
            <div>
                <div class="tenant-name">{{ currentTenantName }}</div>
                <div class="tenant-meta">{{ heroMeta }}</div>
            </div>
            <div class="hero-side">
                <span class="hero-chip">成员 ID {{ auth.currentTenant?.member_id ?? '-' }}</span>
                <span class="hero-chip">部门数 {{ auth.currentTenant?.department_count ?? stats.departments_count ?? '-' }}</span>
                <el-button type="primary" plain :loading="loading" @click="loadOverview">刷新</el-button>
            </div>
        </section>

        <div class="stat-grid">
            <div v-for="item in statsCards" :key="item.label" class="stat-card">
                <div class="stat-label">{{ item.label }}</div>
                <div class="stat-value">{{ item.value }}</div>
                <div class="stat-foot">{{ item.hint }}</div>
                <div class="stat-icon" :style="{ background: item.color }">
                    <AppIcon :name="item.icon" />
                </div>
            </div>
        </div>

        <section class="panel trend-panel">
            <div class="panel-head">
                <div>
                    <div class="panel-title">近 7 天趋势</div>
                    <div class="panel-sub">本租户每日新增成员与租户操作事件数量</div>
                </div>
                <div class="head-right">
                    <span class="legend-dot blue" />新增成员
                    <span class="legend-dot teal" />操作事件
                </div>
            </div>
            <div class="chart-wrap">
                <svg viewBox="0 0 900 240" preserveAspectRatio="none" class="trend-svg">
                    <defs>
                        <linearGradient id="memberAreaGradient" x1="0" y1="0" x2="0" y2="1">
                            <stop offset="0%" stop-color="#409EFF" stop-opacity="0.36" />
                            <stop offset="100%" stop-color="#409EFF" stop-opacity="0.02" />
                        </linearGradient>
                        <linearGradient id="eventAreaGradient" x1="0" y1="0" x2="0" y2="1">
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
                    <polygon :points="memberAreaPoints" fill="url(#memberAreaGradient)" />
                    <polygon :points="eventAreaPoints" fill="url(#eventAreaGradient)" />
                    <polyline :points="memberLinePoints" class="line-blue" />
                    <polyline :points="eventLinePoints" class="line-teal" />
                </svg>
                <div class="x-axis">
                    <span v-for="item in trend" :key="item.date">{{ item.label }}</span>
                </div>
            </div>
        </section>

        <div class="bottom-grid">
            <section class="panel list-panel">
                <div class="panel-head">
                    <div class="panel-title">我的租户</div>
                </div>
                <el-table :data="auth.tenants" size="small" row-key="id" empty-text="暂无可访问租户">
                    <el-table-column prop="code" label="编码" />
                    <el-table-column prop="name" label="名称" />
                    <el-table-column label="状态" width="100">
                        <template #default="{ row }">
                            <el-tag :type="tenantStatusType(row.status)" size="small">
                                {{ tenantStatusText(row.status) }}
                            </el-tag>
                        </template>
                    </el-table-column>
                    <el-table-column label="操作" width="90">
                        <template #default="{ row }">
                            <el-button link type="primary" @click="select(row.id)">进入</el-button>
                        </template>
                    </el-table-column>
                </el-table>
            </section>

            <section class="panel list-panel">
                <div class="panel-head">
                    <div class="panel-title">最近操作审计</div>
                </div>
                <el-table :data="recentEvents" size="small" empty-text="暂无操作记录">
                    <el-table-column label="时间" width="150">
                        <template #default="{ row }">{{ formatDateTime(row.created_at) }}</template>
                    </el-table-column>
                    <el-table-column prop="actor_name" label="操作者" min-width="100" />
                    <el-table-column prop="event_type" label="事件" min-width="160" show-overflow-tooltip />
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
import { useAuthStore } from '@/stores/auth.js';
import { getTenantOverview } from '@/api/overview';
import { formatDateTime } from '@/utils/format.js';

function emptyOverview() {
    return { tenant: null, subscriptions: [], stats: {}, trend: [], recent_events: [] };
}

export default {
    name: 'TenantHome',
    components: { AppIcon },
    data() {
        return {
            auth: useAuthStore(),
            loading: false,
            overview: emptyOverview(),
        };
    },
    computed: {
        tenantId() {
            return this.auth.currentTenant?.tenant_id ?? this.auth.tenants?.[0]?.id ?? null;
        },
        stats() {
            return this.overview.stats ?? {};
        },
        subscriptions() {
            return this.overview.subscriptions ?? [];
        },
        openSubscriptions() {
            return this.subscriptions.filter((item) => item.status === 'open');
        },
        activeSubscriptionNames() {
            const names = new Map();
            for (const item of this.openSubscriptions) {
                if (!['active', 'trialing'].includes(item.effective_status)) continue;
                if (!names.has(item.product_code)) {
                    names.set(
                        item.product_code,
                        `${item.product_name}${item.plan_name ? `（${item.plan_name}）` : ''}`,
                    );
                }
            }
            const list = [...names.values()];
            if (list.length <= 3) return list.join('、');
            return `${list.slice(0, 3).join('、')} 等 ${list.length} 个`;
        },
        currentTenantName() {
            return (
                this.overview.tenant?.name ??
                this.auth.currentTenant?.tenant_name ??
                this.auth.tenants?.find((item) => item.id === this.tenantId)?.name ??
                '尚未选择租户'
            );
        },
        heroMeta() {
            const status =
                this.overview.tenant?.status ??
                this.auth.tenants?.find((item) => item.id === this.tenantId)?.status ??
                '-';
            const productText = this.activeSubscriptionNames
                ? `：${this.activeSubscriptionNames}`
                : '';
            const endDates = this.openSubscriptions
                .map((item) => item.ends_at)
                .filter(Boolean)
                .sort();
            const endText = endDates.length ? ` · 最近到期 ${formatDateTime(endDates[0])}` : '';
            return `状态：${this.tenantStatusText(status)} · 有效订阅 ${this.stats.subscriptions_active ?? 0} 个${productText}${endText}`;
        },
        statsCards() {
            const s = this.stats;
            const quota = s.member_quota ?? {};
            const quotaText = quota.is_unlimited
                ? `配额不限 · 已用 ${quota.used_value ?? 0}`
                : `配额 ${quota.used_value ?? 0} / ${quota.limit_value ?? 0}`;
            const iot = s.iot ?? { enabled: false };
            return [
                {
                    label: '成员数',
                    value: s.members_total ?? '0',
                    hint: `活跃 ${s.members_active ?? 0} · 暂停 ${s.members_suspended ?? 0} · ${quotaText}`,
                    icon: 'user',
                    color: '#409EFF',
                },
                {
                    label: '部门数',
                    value: s.departments_count ?? '0',
                    hint: `组织层级 ${s.organization_depth ?? 0} 级`,
                    icon: 'wms',
                    color: '#18b6a6',
                },
                {
                    label: '当前有效订阅',
                    value: s.subscriptions_active ?? '0',
                    hint: this.activeSubscriptionNames || '暂无有效订阅产品',
                    icon: 'dashboard',
                    color: '#a86bff',
                },
                iot.enabled
                    ? {
                          label: 'IoT 在线网关',
                          value: `${iot.gateways_online ?? 0} / ${iot.gateways ?? 0}`,
                          hint: `设备 ${iot.devices ?? 0} · 端点在线 ${iot.endpoints_online ?? 0}/${iot.endpoints ?? 0} · 点位 ${iot.points ?? 0}（已采集 ${iot.points_with_value ?? 0}）`,
                          icon: 'rfid',
                          color: '#e6a23c',
                      }
                    : {
                          label: 'IoT 接入',
                          value: '未订阅',
                          hint: '在平台开通 IoT 产品订阅后可使用',
                          icon: 'rfid',
                          color: '#c0c4cc',
                      },
            ];
        },
        trend() {
            return this.overview.trend ?? [];
        },
        recentEvents() {
            return this.overview.recent_events ?? [];
        },
        seriesScale() {
            const values = this.trend.flatMap((item) => [
                Number(item.new_members ?? 0),
                Number(item.events ?? 0),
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
                member: build('new_members'),
                event: build('events'),
            };
        },
        memberLinePoints() {
            return this.chartPoints.member.line;
        },
        memberAreaPoints() {
            return this.chartPoints.member.area;
        },
        eventLinePoints() {
            return this.chartPoints.event.line;
        },
        eventAreaPoints() {
            return this.chartPoints.event.area;
        },
    },
    watch: {
        tenantId(newId) {
            if (newId) this.loadOverview();
        },
    },
    mounted() {
        this.loadOverview();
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
        async loadOverview() {
            const tenantId = this.tenantId;
            if (!tenantId) {
                this.overview = emptyOverview();
                return;
            }
            this.loading = true;
            try {
                const response = await getTenantOverview(tenantId);
                const data = response.data.data;
                if (!data.ok) {
                    ElMessage.error(data.error ?? '工作台概览加载失败');
                    return;
                }
                this.overview = data;
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '工作台概览加载失败');
            } finally {
                this.loading = false;
            }
        },
        async select(tenantId) {
            try {
                await this.auth.selectTenant(tenantId);
                await this.loadOverview();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '成员身份校验失败');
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
.panel {
    background: #ffffff;
    border-radius: 10px;
    box-shadow: 0 1px 4px rgba(31, 45, 61, 0.06);
}
.tenant-hero {
    position: relative;
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 16px;
    padding: 18px 20px;
    overflow: hidden;
}
.tenant-name {
    font-size: 18px;
    font-weight: 700;
    color: #1f2d3d;
}
.tenant-meta {
    margin-top: 6px;
    font-size: 12px;
    color: #909399;
}
.hero-side {
    display: flex;
    align-items: center;
    gap: 8px;
    flex-shrink: 0;
}
.hero-chip {
    padding: 4px 10px;
    border-radius: 12px;
    background: #f4f6fa;
    color: #606266;
    font-size: 12px;
    white-space: nowrap;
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
