<template>
    <div class="dashboard">
        <section class="panel tenant-hero">
            <div>
                <div class="tenant-name">{{ currentTenantName }}</div>
                <div class="tenant-meta">状态：{{ currentTenantStatus }} · 套餐：企业版 · 成员配额 160</div>
            </div>
            <el-button v-if="firstTenantId" type="primary" plain @click="select(firstTenantId)">
                校验当前成员身份
            </el-button>
            <el-alert
                v-if="auth.currentTenant"
                class="tenant-result"
                type="success"
                :closable="false"
                :title="`租户 ${auth.currentTenant.tenant_id} · 成员 ${auth.currentTenant.member_id} · 部门数 ${auth.currentTenant.department_count}`"
            />
        </section>

        <div class="stat-grid">
            <div v-for="item in stats" :key="item.label" class="stat-card">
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
                    <div class="panel-title">成员增长趋势</div>
                    <div class="panel-sub">本月新增与活跃成员变化</div>
                </div>
                <div class="head-right">
                    <span class="legend-dot blue" />新增成员
                    <span class="legend-dot teal" />活跃成员
                    <span class="sample-tag">示例数据</span>
                </div>
            </div>
            <div class="chart-wrap">
                <svg viewBox="0 0 900 240" preserveAspectRatio="none" class="trend-svg">
                    <defs>
                        <linearGradient id="memberAreaGradient" x1="0" y1="0" x2="0" y2="1">
                            <stop offset="0%" stop-color="#409EFF" stop-opacity="0.36" />
                            <stop offset="100%" stop-color="#409EFF" stop-opacity="0.02" />
                        </linearGradient>
                        <linearGradient id="activeMemberGradient" x1="0" y1="0" x2="0" y2="1">
                            <stop offset="0%" stop-color="#18b6a6" stop-opacity="0.3" />
                            <stop offset="100%" stop-color="#18b6a6" stop-opacity="0.02" />
                        </linearGradient>
                    </defs>
                    <g class="grid-lines">
                        <line v-for="y in [30, 80, 130, 180, 220]" :key="y" x1="40" :y1="y" x2="900" :y2="y" />
                        <line v-for="x in [160, 280, 400, 520, 640, 760, 880]" :key="x" :x1="x" y1="30" :x2="x" y2="220" />
                    </g>
                    <g class="y-labels">
                        <text x="4" y="34">40</text>
                        <text x="4" y="84">30</text>
                        <text x="4" y="134">20</text>
                        <text x="4" y="184">10</text>
                        <text x="14" y="224">0</text>
                    </g>
                    <polygon
                        points="40,220 160,208 280,186 400,164 520,130 640,96 760,72 880,58 900,54 900,220"
                        fill="url(#memberAreaGradient)"
                    />
                    <polygon
                        points="40,220 160,214 280,204 400,190 520,172 640,148 760,128 880,112 900,108 900,220"
                        fill="url(#activeMemberGradient)"
                    />
                    <polyline points="40,220 160,208 280,186 400,164 520,130 640,96 760,72 880,58 900,54" class="line-blue" />
                    <polyline points="40,220 160,214 280,204 400,190 520,172 640,148 760,128 880,112 900,108" class="line-teal" />
                    <line x1="640" y1="30" x2="640" y2="220" class="marker-line" />
                    <g class="tooltip">
                        <rect x="654" y="60" width="96" height="62" rx="6" />
                        <text x="666" y="80">第 6 月</text>
                        <circle cx="668" cy="95" r="3" fill="#409EFF" />
                        <text x="678" y="99">新增 12</text>
                        <circle cx="668" cy="113" r="3" fill="#18b6a6" />
                        <text x="678" y="117">活跃 86</text>
                    </g>
                </svg>
                <div class="x-axis">
                    <span v-for="month in months" :key="month">{{ month }}</span>
                </div>
            </div>
        </section>

        <div class="bottom-grid">
            <section class="panel list-panel">
                <div class="panel-head">
                    <div class="panel-title">我的租户</div>
                    <span class="sample-tag">示例数据</span>
                </div>
                <el-table :data="auth.tenants" size="small" row-key="id">
                    <el-table-column prop="code" label="编码" />
                    <el-table-column prop="name" label="名称" />
                    <el-table-column prop="status" label="状态" />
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
                    <span class="sample-tag">示例数据</span>
                </div>
                <el-table :data="recentEvents" size="small">
                    <el-table-column prop="time" label="时间" width="110" />
                    <el-table-column prop="actor" label="操作者" />
                    <el-table-column prop="action" label="事件" />
                    <el-table-column prop="result" label="结果" />
                </el-table>
            </section>
        </div>
    </div>
</template>

<script>
import { ElMessage } from 'element-plus';
import AppIcon from '@/components/AppIcon.vue';
import { useAuthStore } from '@/stores/auth.js';

export default {
    name: 'TenantHome',
    components: { AppIcon },
    data() {
        return {
            auth: useAuthStore(),
            months: ['1月', '2月', '3月', '4月', '5月', '6月', '7月', '8月'],
            stats: [
                { label: '成员数', value: '128', hint: '活跃成员 116', icon: 'user', color: '#409EFF' },
                { label: '部门数', value: '12', hint: '组织层级 5 级', icon: 'wms', color: '#18b6a6' },
                { label: '成员配额', value: '160', hint: '已用 128 / 160', icon: 'dashboard', color: '#a86bff' },
                { label: '存储用量', value: '8 GB', hint: '配额 100 GB', icon: 'db', color: '#e6a23c' },
            ],
            recentEvents: [
                { time: '10:24', actor: 'tenant_owner', action: '邀请成员', result: '成功' },
                { time: '09:52', actor: 'tenant_admin', action: '调整角色', result: '成功' },
                { time: '09:18', actor: 'system', action: '配额用量更新', result: '完成' },
                { time: '08:40', actor: 'unknown', action: '越权访问', result: '拒绝' },
            ],
        };
    },
    computed: {
        currentTenantName() {
            return this.auth.tenants?.[0]?.name ?? '尚未加载租户';
        },
        currentTenantStatus() {
            return this.auth.tenants?.[0]?.status ?? '-';
        },
        firstTenantId() {
            return this.auth.tenants?.[0]?.id ?? null;
        },
    },
    methods: {
        async select(tenantId) {
            try {
                await this.auth.selectTenant(tenantId);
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
.tenant-result {
    position: absolute;
    right: 20px;
    bottom: 8px;
    width: 380px;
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
    font-size: 12px;
    color: #909399;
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
.sample-tag {
    padding: 2px 8px;
    border-radius: 10px;
    background: #f4f4f5;
    color: #909399;
    font-size: 11px;
}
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
.marker-line {
    stroke: #18b6a6;
    stroke-width: 1;
    stroke-dasharray: 4 4;
}
.tooltip rect {
    fill: #ffffff;
    stroke: #e4e7ed;
}
.tooltip text {
    fill: #606266;
    font-size: 11px;
}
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
