<template>
    <div class="iot-page">
        <div class="page-head">
            <div>
                <h2>数据告警</h2>
                <p>配置点位阈值、连续次数、持续时间和端点离线告警；支持站内通知、邮件通知、告警确认与恢复通知。</p>
            </div>
            <div class="page-actions">
                <el-button @click="loadAll">刷新</el-button>
                <el-button v-if="canManage" type="primary" @click="openCreateRule">新建告警规则</el-button>
            </div>
        </div>

        <el-card shadow="never">
            <template #header>
                <div class="card-head">
                    <span class="card-title">告警规则</span>
                    <span class="muted">共 {{ alertRules.length }} 条</span>
                </div>
            </template>
            <el-table :data="alertRules" v-loading="loading" size="small" empty-text="暂无告警规则">
                <el-table-column prop="name" label="规则名称" min-width="140" />
                <el-table-column label="设备" min-width="140">
                    <template #default="{ row }">{{ row.device_name }}（{{ row.device_code }}）</template>
                </el-table-column>
                <el-table-column label="目标" min-width="150">
                    <template #default="{ row }">{{ targetText(row) }}</template>
                </el-table-column>
                <el-table-column label="条件" min-width="180" show-overflow-tooltip>
                    <template #default="{ row }">{{ conditionText(row) }}</template>
                </el-table-column>
                <el-table-column label="级别" width="80">
                    <template #default="{ row }">
                        <el-tag :type="severityType(row.severity)" size="small">{{ severityText(row.severity) }}</el-tag>
                    </template>
                </el-table-column>
                <el-table-column label="通知" min-width="120">
                    <template #default="{ row }">
                        <el-tag v-if="row.notify_in_app" size="small" type="primary" class="mr4">站内</el-tag>
                        <el-tag v-if="row.notify_email" size="small" type="success" class="mr4">邮件</el-tag>
                        <span class="muted">{{ recipientsText(row) }}</span>
                    </template>
                </el-table-column>
                <el-table-column label="状态" width="80">
                    <template #default="{ row }">
                        <el-tag :type="row.is_enabled ? 'success' : 'info'" size="small">
                            {{ row.is_enabled ? '启用' : '停用' }}
                        </el-tag>
                    </template>
                </el-table-column>
                <el-table-column v-if="canManage" label="操作" width="130" fixed="right">
                    <template #default="{ row }">
                        <el-button link type="primary" @click="openEditRule(row)">编辑</el-button>
                        <el-button link type="danger" @click="removeRule(row)">删除</el-button>
                    </template>
                </el-table-column>
            </el-table>
        </el-card>

        <el-card shadow="never">
            <template #header>
                <div class="card-head">
                    <span class="card-title">告警记录</span>
                    <div class="record-head-right">
                        <el-tag type="danger" size="small">当前活跃 {{ activeCount }}</el-tag>
                        <el-select v-model="alertFilters.status" clearable placeholder="状态" class="filter-select" @change="searchAlerts">
                            <el-option label="活跃" value="active" />
                            <el-option label="已恢复" value="resolved" />
                        </el-select>
                        <el-select v-model="alertFilters.severity" clearable placeholder="级别" class="filter-select" @change="searchAlerts">
                            <el-option label="提醒" value="info" />
                            <el-option label="警告" value="warning" />
                            <el-option label="严重" value="critical" />
                        </el-select>
                    </div>
                </div>
            </template>
            <el-table :data="alerts" v-loading="loading" size="small" empty-text="暂无告警记录">
                <el-table-column label="级别" width="80">
                    <template #default="{ row }">
                        <el-tag :type="severityType(row.severity)" size="small">{{ severityText(row.severity) }}</el-tag>
                    </template>
                </el-table-column>
                <el-table-column prop="rule_name" label="规则" min-width="140" />
                <el-table-column label="设备/目标" min-width="180">
                    <template #default="{ row }">
                        <div>{{ row.device_name || row.device_code || '-' }}</div>
                        <div class="muted">{{ alertTargetText(row) }}</div>
                    </template>
                </el-table-column>
                <el-table-column label="触发值" width="100">
                    <template #default="{ row }">{{ formatValue(row.trigger_value) }}</template>
                </el-table-column>
                <el-table-column label="状态" width="90">
                    <template #default="{ row }">
                        <el-tag :type="row.status === 'active' ? 'danger' : 'success'" size="small">
                            {{ row.status === 'active' ? '活跃' : '已恢复' }}
                        </el-tag>
                    </template>
                </el-table-column>
                <el-table-column label="触发时间" min-width="160">
                    <template #default="{ row }">{{ formatDateTime(row.triggered_at) }}</template>
                </el-table-column>
                <el-table-column label="恢复" min-width="190">
                    <template #default="{ row }">
                        <template v-if="row.resolved_at">
                            <div>{{ formatDateTime(row.resolved_at) }} · 值 {{ formatValue(row.resolved_value) }}</div>
                        </template>
                        <span v-else class="muted">-</span>
                    </template>
                </el-table-column>
                <el-table-column label="确认" min-width="160">
                    <template #default="{ row }">
                        <template v-if="row.acknowledged_at">
                            <div>{{ row.acknowledged_by_name || '成员' }}</div>
                            <div class="muted">{{ formatDateTime(row.acknowledged_at) }}</div>
                        </template>
                        <el-button v-else-if="canManage" link type="primary" @click="ack(row)">确认告警</el-button>
                        <span v-else class="muted">未确认</span>
                    </template>
                </el-table-column>
            </el-table>
            <div class="pager">
                <el-pagination
                    background
                    layout="total, prev, pager, next"
                    :total="Number(alertTotal)"
                    :page-size="pageSize"
                    :current-page="page"
                    @current-change="onPageChange"
                />
            </div>
        </el-card>

        <el-dialog v-model="ruleFormVisible" :title="ruleForm.id ? '编辑告警规则' : '新建告警规则'" width="760px">
            <el-form :model="ruleForm" label-width="110px">
                <el-form-item label="规则名称" required>
                    <el-input v-model="ruleForm.name" maxlength="120" placeholder="如 温度超限告警" />
                </el-form-item>
                <el-form-item label="所属设备" required>
                    <el-select v-model="ruleForm.device_id" class="full-width" @change="onRuleDeviceChange">
                        <el-option v-for="dev in devices" :key="dev.id" :label="`${dev.name}（${dev.code}）`" :value="dev.id" />
                    </el-select>
                </el-form-item>
                <el-form-item label="监控目标" required>
                    <el-radio-group v-model="ruleForm.target_type" @change="onTargetTypeChange">
                        <el-radio value="point">数据点位</el-radio>
                        <el-radio value="endpoint">协议端点离线</el-radio>
                    </el-radio-group>
                </el-form-item>

                <template v-if="ruleForm.target_type === 'point'">
                    <el-form-item label="点位" required>
                        <el-select v-model="ruleForm.target_point_id" filterable class="full-width" placeholder="选择原始或计算点位">
                            <el-option v-for="point in pointOptions" :key="point.id" :label="point.label" :value="point.id" />
                        </el-select>
                    </el-form-item>
                    <el-form-item label="条件" required>
                        <div class="condition-line">
                            <el-select v-model="ruleForm.operator" class="operator-select">
                                <el-option label="大于 >" value="gt" />
                                <el-option label="大于等于 ≥" value="gte" />
                                <el-option label="小于 <" value="lt" />
                                <el-option label="小于等于 ≤" value="lte" />
                                <el-option label="等于 =" value="eq" />
                                <el-option label="不等于 ≠" value="neq" />
                                <el-option label="区间 between" value="between" />
                            </el-select>
                            <el-input-number v-model="ruleForm.threshold_value" :precision="4" :step="1" class="threshold-input" />
                            <template v-if="ruleForm.operator === 'between'">
                                <span class="muted">~</span>
                                <el-input-number v-model="ruleForm.threshold_value_max" :precision="4" :step="1" class="threshold-input" />
                            </template>
                        </div>
                    </el-form-item>
                </template>
                <template v-else>
                    <el-form-item label="协议端点" required>
                        <el-select v-model="ruleForm.target_endpoint_id" filterable class="full-width" placeholder="选择端点">
                            <el-option v-for="ep in endpointOptions" :key="ep.id" :label="ep.label" :value="ep.id" />
                        </el-select>
                    </el-form-item>
                    <el-alert type="info" :closable="false" title="当 Agent 上报该端点 IP+端口为离线且满足连续次数/持续时间时触发告警，恢复在线后自动解除。" class="mb12" />
                </template>

                <el-form-item label="连续次数">
                    <el-input-number v-model="ruleForm.consecutive_count" :min="1" :max="1000" />
                    <span class="hint ml8">连续满足条件多少次后触发</span>
                </el-form-item>
                <el-form-item label="持续时间(秒)">
                    <el-input-number v-model="ruleForm.duration_seconds" :min="0" :max="86400" :step="10" />
                    <span class="hint ml8">0 表示不要求持续时间</span>
                </el-form-item>
                <el-form-item label="严重级别">
                    <el-select v-model="ruleForm.severity" class="full-width">
                        <el-option label="提醒 info" value="info" />
                        <el-option label="警告 warning" value="warning" />
                        <el-option label="严重 critical" value="critical" />
                    </el-select>
                </el-form-item>
                <el-form-item label="重复通知(秒)">
                    <el-input-number v-model="ruleForm.cooldown_seconds" :min="0" :max="86400" :step="60" />
                    <span class="hint ml8">0 表示不重复通知</span>
                </el-form-item>
                <el-form-item label="通知方式">
                    <el-checkbox v-model="ruleForm.notify_in_app">站内通知</el-checkbox>
                    <el-checkbox v-model="ruleForm.notify_email">邮件通知</el-checkbox>
                    <el-checkbox v-model="ruleForm.notify_on_resolve">恢复时通知</el-checkbox>
                </el-form-item>
                <el-form-item label="通知成员">
                    <el-select
                        v-model="ruleForm.recipient_member_ids"
                        multiple
                        filterable
                        collapse-tags
                        collapse-tags-tooltip
                        class="full-width"
                        placeholder="不选则默认通知租户所有者与管理员"
                    >
                        <el-option v-for="member in members" :key="member.id" :label="member.display_name || member.username || member.id" :value="member.id" />
                    </el-select>
                    <div class="hint">留空时默认通知当前租户所有者与管理员。</div>
                </el-form-item>
                <el-form-item v-if="ruleForm.id" label="启用">
                    <el-switch v-model="ruleForm.is_enabled" active-text="启用" inactive-text="停用" />
                </el-form-item>
            </el-form>
            <template #footer>
                <el-button @click="ruleFormVisible = false">取消</el-button>
                <el-button type="primary" :loading="saving" @click="submitRule">保存</el-button>
            </template>
        </el-dialog>
    </div>
</template>

<script>
import { ElMessage, ElMessageBox } from 'element-plus';
import { useAuthStore } from '@/stores/auth.js';
import {
    ackAlert,
    createAlertRule,
    deleteAlertRule,
    getDevice,
    listAlertRules,
    listAlerts,
    listDevices,
    updateAlertRule,
} from '@/api/iot';
import { listMembers } from '@/api/rbac';
import { formatDateTime } from '@/utils/format.js';

function emptyRuleForm() {
    return {
        id: null,
        device_id: '',
        name: '',
        target_type: 'point',
        target_point_id: '',
        target_endpoint_id: '',
        operator: 'gt',
        threshold_value: 0,
        threshold_value_max: 100,
        consecutive_count: 1,
        duration_seconds: 0,
        severity: 'warning',
        cooldown_seconds: 300,
        notify_in_app: true,
        notify_email: false,
        notify_on_resolve: true,
        recipient_member_ids: [],
        is_enabled: true,
        version: 1,
    };
}

export default {
    name: 'TenantIotAlerts',
    data() {
        return {
            auth: useAuthStore(),
            devices: [],
            members: [],
            alertRules: [],
            alerts: [],
            alertTotal: '0',
            activeCount: '0',
            loading: false,
            saving: false,
            page: 1,
            pageSize: 20,
            alertFilters: { status: '', severity: '' },
            ruleFormVisible: false,
            ruleForm: emptyRuleForm(),
            pointOptions: [],
            endpointOptions: [],
        };
    },
    computed: {
        tenantId() {
            return this.auth.currentTenant?.tenant_id ?? this.auth.tenants?.[0]?.id ?? null;
        },
        canManage() {
            return this.auth.permissions.includes('tenant:iot:alerting:manage');
        },
    },
    mounted() {
        const alertId = this.$route.query.alert_id;
        this.loadAll();
        if (alertId) {
            this.alertFilters.status = '';
        }
    },
    methods: {
        formatDateTime,
        formatValue(value) {
            if (value === null || value === undefined) return '-';
            if (typeof value === 'number') {
                return Number.isInteger(value) ? String(value) : String(Number(value.toFixed(6)));
            }
            if (typeof value === 'boolean') return value ? 'true' : 'false';
            return typeof value === 'string' ? value : JSON.stringify(value);
        },
        severityText(value) {
            return { info: '提醒', warning: '警告', critical: '严重' }[value] ?? value;
        },
        severityType(value) {
            return { info: 'info', warning: 'warning', critical: 'danger' }[value] ?? 'info';
        },
        operatorText(value) {
            return (
                { gt: '>', gte: '≥', lt: '<', lte: '≤', eq: '=', neq: '≠', between: 'between' }[value] ??
                value
            );
        },
        targetText(row) {
            if (row.target_type === 'endpoint') {
                return `端点 ${row.endpoint_name || ''}（${row.endpoint_code || '-'}）`;
            }
            return `${row.point_kind === 'virtual' ? '计算点位 ' : '点位 '}${row.point_name || ''}（${row.point_code || '-'}）`;
        },
        conditionText(row) {
            if (row.target_type === 'endpoint') {
                const duration = Number(row.duration_seconds ?? 0);
                return `IP+端口离线${duration > 0 ? `持续 ${duration} 秒` : ''}（连续 ${row.consecutive_count} 次）`;
            }
            const threshold =
                row.operator === 'between'
                    ? `${row.threshold_value} ~ ${row.threshold_value_max}`
                    : row.threshold_value;
            return `值 ${this.operatorText(row.operator)} ${threshold} · 连续 ${row.consecutive_count} 次 · 持续 ${row.duration_seconds} 秒`;
        },
        recipientsText(row) {
            const ids = row.recipient_member_ids ?? [];
            return ids.length ? `${ids.length} 人` : '默认管理员';
        },
        alertTargetText(row) {
            if (row.target_type === 'endpoint') {
                return `端点 ${row.endpoint_name || ''}（${row.endpoint_code || '-'}）`;
            }
            return `${row.point_kind === 'virtual' ? '计算点位 ' : '点位 '}${row.point_name || ''}（${row.point_code || '-'}）`;
        },
        async loadAll() {
            if (!this.tenantId) return;
            this.loading = true;
            try {
                const [devicesRes, rulesRes] = await Promise.all([
                    listDevices(this.tenantId),
                    listAlertRules(this.tenantId),
                ]);
                this.devices = devicesRes.data.data.items ?? [];
                const rulesData = rulesRes.data.data;
                if (!rulesData.ok) {
                    ElMessage.error(rulesData.error ?? '告警规则加载失败');
                } else {
                    this.alertRules = rulesData.items ?? [];
                }
                await this.loadAlerts();
                this.loadMembers();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '加载失败');
            } finally {
                this.loading = false;
            }
        },
        async loadMembers() {
            if (!this.tenantId || !this.auth.permissions.includes('tenant:member:list')) return;
            try {
                const response = await listMembers(this.tenantId, { limit: 100, offset: 0 });
                this.members = response.data.data.items ?? [];
            } catch {
                this.members = [];
            }
        },
        async loadAlerts() {
            if (!this.tenantId) return;
            try {
                const response = await listAlerts(this.tenantId, {
                    limit: this.pageSize,
                    offset: (this.page - 1) * this.pageSize,
                    status: this.alertFilters.status || undefined,
                    severity: this.alertFilters.severity || undefined,
                });
                const data = response.data.data;
                if (!data.ok) {
                    ElMessage.error(data.error ?? '告警记录加载失败');
                    return;
                }
                this.alerts = data.items ?? [];
                this.alertTotal = data.total ?? '0';
                this.activeCount = data.active_count ?? '0';
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '告警记录加载失败');
            }
        },
        searchAlerts() {
            this.page = 1;
            this.loadAlerts();
        },
        onPageChange(page) {
            this.page = page;
            this.loadAlerts();
        },
        async loadDeviceTargets(deviceId) {
            this.pointOptions = [];
            this.endpointOptions = [];
            if (!deviceId) return;
            try {
                const response = await getDevice(this.tenantId, deviceId);
                const detail = response.data.data.device;
                this.pointOptions = [
                    ...(detail.endpoints ?? []).flatMap((endpoint) =>
                        (endpoint.points ?? []).map((point) => ({
                            id: point.id,
                            label: `${endpoint.code}.${point.name}（${point.code}）`,
                        })),
                    ),
                    ...(detail.virtual_points ?? []).map((point) => ({
                        id: point.id,
                        label: `计算:${point.name}（${point.code}）`,
                    })),
                ];
                this.endpointOptions = (detail.endpoints ?? []).map((endpoint) => ({
                    id: endpoint.id,
                    label: `${endpoint.name}（${endpoint.code} · ${endpoint.host}:${endpoint.port}）`,
                }));
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '设备目标加载失败');
            }
        },
        onRuleDeviceChange(deviceId) {
            this.ruleForm.target_point_id = '';
            this.ruleForm.target_endpoint_id = '';
            this.loadDeviceTargets(deviceId);
        },
        onTargetTypeChange(type) {
            if (type === 'point') {
                this.ruleForm.target_endpoint_id = '';
            } else {
                this.ruleForm.target_point_id = '';
            }
        },
        openCreateRule() {
            if (!this.devices.length) {
                ElMessage.warning('请先创建设备');
                return;
            }
            this.ruleForm = { ...emptyRuleForm(), device_id: this.devices[0].id };
            this.loadDeviceTargets(this.ruleForm.device_id);
            this.ruleFormVisible = true;
        },
        async openEditRule(row) {
            this.ruleForm = {
                id: row.id,
                device_id: row.device_id,
                name: row.name,
                target_type: row.target_type,
                target_point_id: row.target_point_id ?? '',
                target_endpoint_id: row.target_endpoint_id ?? '',
                operator: row.operator ?? 'gt',
                threshold_value: Number(row.threshold_value ?? 0),
                threshold_value_max: Number(row.threshold_value_max ?? 0),
                consecutive_count: row.consecutive_count,
                duration_seconds: row.duration_seconds,
                severity: row.severity,
                cooldown_seconds: row.cooldown_seconds,
                notify_in_app: row.notify_in_app,
                notify_email: row.notify_email,
                notify_on_resolve: row.notify_on_resolve,
                recipient_member_ids: row.recipient_member_ids ?? [],
                is_enabled: row.is_enabled,
                version: row.version,
            };
            await this.loadDeviceTargets(row.device_id);
            this.ruleFormVisible = true;
        },
        async submitRule() {
            const form = this.ruleForm;
            if (!form.device_id || !String(form.name ?? '').trim()) {
                ElMessage.warning('请填写规则名称和所属设备');
                return;
            }
            if (form.target_type === 'point' && !form.target_point_id) {
                ElMessage.warning('请选择监控点位');
                return;
            }
            if (form.target_type === 'endpoint' && !form.target_endpoint_id) {
                ElMessage.warning('请选择协议端点');
                return;
            }
            if (!form.notify_in_app && !form.notify_email) {
                ElMessage.warning('至少选择一种通知方式');
                return;
            }
            const payload = {
                device_id: form.device_id,
                name: String(form.name).trim(),
                target_type: form.target_type,
                target_point_id: form.target_type === 'point' ? form.target_point_id : null,
                target_endpoint_id: form.target_type === 'endpoint' ? form.target_endpoint_id : null,
                operator: form.target_type === 'point' ? form.operator : null,
                threshold_value:
                    form.target_type === 'point' ? String(form.threshold_value) : null,
                threshold_value_max:
                    form.target_type === 'point' && form.operator === 'between'
                        ? String(form.threshold_value_max)
                        : null,
                consecutive_count: Number(form.consecutive_count),
                duration_seconds: Number(form.duration_seconds),
                severity: form.severity,
                cooldown_seconds: Number(form.cooldown_seconds),
                notify_in_app: form.notify_in_app,
                notify_email: form.notify_email,
                notify_on_resolve: form.notify_on_resolve,
                recipient_member_ids: form.recipient_member_ids ?? [],
                is_enabled: form.is_enabled,
            };
            this.saving = true;
            try {
                const response = form.id
                    ? await updateAlertRule(this.tenantId, form.id, {
                          ...payload,
                          version: form.version,
                      })
                    : await createAlertRule(this.tenantId, payload);
                const data = response.data.data;
                if (!data.ok) {
                    ElMessage.error(data.error ?? '保存失败');
                    return;
                }
                ElMessage.success('告警规则已保存');
                this.ruleFormVisible = false;
                await this.loadAll();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '保存失败');
            } finally {
                this.saving = false;
            }
        },
        async removeRule(row) {
            try {
                await ElMessageBox.confirm(
                    `确定删除告警规则「${row.name}」吗？当前活跃告警会被标记为已恢复，历史告警记录保留。`,
                    '提示',
                    { type: 'warning' },
                );
            } catch {
                return;
            }
            try {
                const response = await deleteAlertRule(this.tenantId, row.id, row.version);
                if (!response.data.data.ok) {
                    ElMessage.error(response.data.data.error ?? '删除失败');
                    return;
                }
                ElMessage.success('规则已删除');
                await this.loadAll();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '删除失败');
            }
        },
        async ack(row) {
            try {
                const response = await ackAlert(this.tenantId, row.id);
                if (!response.data.data.ok) {
                    ElMessage.error(response.data.data.error ?? '确认失败');
                    return;
                }
                ElMessage.success('告警已确认');
                await this.loadAlerts();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '确认失败');
            }
        },
    },
};
</script>

<style scoped>
.iot-page { display: flex; flex-direction: column; gap: 16px; }
.page-head { display: flex; justify-content: space-between; align-items: flex-start; gap: 16px; }
.page-head h2 { margin: 0; font-size: 20px; color: #1f2d3d; }
.page-head p { margin: 6px 0 0; font-size: 13px; color: #909399; }
.page-actions { display: flex; gap: 8px; }
.card-head { display: flex; justify-content: space-between; align-items: center; gap: 12px; }
.card-title { font-weight: 600; color: #303133; }
.record-head-right { display: flex; align-items: center; gap: 8px; }
.filter-select { width: 120px; }
.full-width { width: 100%; }
.muted { color: #909399; font-size: 12px; }
.mr4 { margin-right: 4px; }
.ml8 { margin-left: 8px; }
.mb12 { margin-bottom: 12px; }
.hint { margin-top: 6px; font-size: 12px; color: #909399; }
.condition-line { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; }
.operator-select { width: 150px; }
.threshold-input { width: 150px; }
.pager { display: flex; justify-content: flex-end; margin-top: 12px; }
</style>
