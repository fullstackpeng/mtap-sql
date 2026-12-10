<template>
    <div class="dashboard">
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
                    <div class="panel-title">租户增长趋势</div>
                    <div class="panel-sub">新增租户与活跃租户变化</div>
                </div>
                <div class="head-right">
                    <span class="legend-dot blue" />新增租户
                    <span class="legend-dot teal" />活跃租户
                    <span class="sample-tag">示例数据</span>
                </div>
            </div>
            <div class="chart-wrap">
                <svg viewBox="0 0 900 240" preserveAspectRatio="none" class="trend-svg">
                    <defs>
                        <linearGradient id="tenantAreaGradient" x1="0" y1="0" x2="0" y2="1">
                            <stop offset="0%" stop-color="#409EFF" stop-opacity="0.36" />
                            <stop offset="100%" stop-color="#409EFF" stop-opacity="0.02" />
                        </linearGradient>
                        <linearGradient id="activeAreaGradient" x1="0" y1="0" x2="0" y2="1">
                            <stop offset="0%" stop-color="#18b6a6" stop-opacity="0.3" />
                            <stop offset="100%" stop-color="#18b6a6" stop-opacity="0.02" />
                        </linearGradient>
                    </defs>
                    <g class="grid-lines">
                        <line v-for="y in [30, 80, 130, 180, 220]" :key="y" x1="40" :y1="y" x2="900" :y2="y" />
                        <line v-for="x in [180, 320, 460, 600, 740, 880]" :key="x" :x1="x" y1="30" :x2="x" y2="220" />
                    </g>
                    <g class="y-labels">
                        <text x="4" y="34">80</text>
                        <text x="4" y="84">60</text>
                        <text x="4" y="134">40</text>
                        <text x="4" y="184">20</text>
                        <text x="14" y="224">0</text>
                    </g>
                    <polygon
                        points="40,220 180,206 320,178 460,140 600,104 740,72 880,54 900,52 900,220"
                        fill="url(#tenantAreaGradient)"
                    />
                    <polygon
                        points="40,220 180,214 320,198 460,176 600,150 740,126 880,108 900,104 900,220"
                        fill="url(#activeAreaGradient)"
                    />
                    <polyline points="40,220 180,206 320,178 460,140 600,104 740,72 880,54 900,52" class="line-blue" />
                    <polyline points="40,220 180,214 320,198 460,176 600,150 740,126 880,108 900,104" class="line-teal" />
                    <line x1="600" y1="30" x2="600" y2="220" class="marker-line" />
                    <g class="tooltip">
                        <rect x="614" y="46" width="96" height="62" rx="6" />
                        <text x="626" y="66">第 5 周</text>
                        <circle cx="628" cy="81" r="3" fill="#409EFF" />
                        <text x="638" y="85">新增 12</text>
                        <circle cx="628" cy="99" r="3" fill="#18b6a6" />
                        <text x="638" y="103">活跃 86</text>
                    </g>
                </svg>
                <div class="x-axis">
                    <span v-for="week in weeks" :key="week">{{ week }}</span>
                </div>
            </div>
        </section>

        <div class="bottom-grid">
            <section class="panel list-panel">
                <div class="panel-head">
                    <div class="panel-title">最近开通租户</div>
                    <span class="sample-tag">示例数据</span>
                </div>
                <el-table :data="recentTenants" size="small">
                    <el-table-column prop="name" label="租户" />
                    <el-table-column prop="code" label="编码" />
                    <el-table-column prop="plan" label="套餐" />
                    <el-table-column prop="status" label="状态" />
                </el-table>
            </section>

            <section class="panel list-panel">
                <div class="panel-head">
                    <div class="panel-title">最近审计事件</div>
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
import AppIcon from '@/components/AppIcon.vue';

export default {
    name: 'PlatformHome',
    components: { AppIcon },
    data() {
        return {
            weeks: ['第1周', '第2周', '第3周', '第4周', '第5周', '第6周', '第7周', '第8周'],
            stats: [
                { label: '租户总数', value: '128', hint: '本月新增 12', icon: 'wms', color: '#409EFF' },
                { label: '活跃租户', value: '96', hint: '活跃率 75%', icon: 'overview', color: '#18b6a6' },
                { label: '订阅总数', value: '214', hint: '有效订阅 198', icon: 'dashboard', color: '#a86bff' },
                { label: '待处理事项', value: '12', hint: '7 天内到期 5', icon: 'bell', color: '#e6a23c' },
            ],
            recentTenants: [
                { name: '华东制造', code: 'huadong-mfg', plan: '企业版', status: '活跃' },
                { name: '南方物流', code: 'nanfang-logistics', plan: '专业版', status: '试用' },
                { name: '海城零售', code: 'haicheng-retail', plan: '企业版', status: '活跃' },
                { name: '北辰科技', code: 'beichen-tech', plan: '基础版', status: '待审核' },
            ],
            recentEvents: [
                { time: '10:24', actor: 'platform_owner', action: '开通租户', result: '成功' },
                { time: '09:52', actor: 'security_admin', action: '授予角色', result: '成功' },
                { time: '09:18', actor: 'system', action: '订阅到期提醒', result: '完成' },
                { time: '08:40', actor: 'unknown', action: '登录失败', result: '拒绝' },
            ],
        };
    },
};
</script>

<style scoped>
.dashboard {
    display: flex;
    flex-direction: column;
    gap: 16px;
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
