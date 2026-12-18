<template>
    <div class="iot-page">
        <div class="page-head">
            <div>
                <h2>数据加工</h2>
                <p>设备级计算点位：支持基于点位最新值的表达式计算，以及基于历史时序的滑动窗口聚合。</p>
            </div>
            <div class="page-actions">
                <el-select v-model="filterDeviceId" clearable filterable placeholder="按设备筛选" class="device-filter" @change="loadItems">
                    <el-option v-for="dev in devices" :key="dev.id" :label="`${dev.name}（${dev.code}）`" :value="dev.id" />
                </el-select>
                <el-button @click="loadItems">刷新</el-button>
                <el-button v-if="canManage" type="primary" @click="openCreate">新建计算点位</el-button>
            </div>
        </div>

        <el-table :data="items" v-loading="loading" size="small" empty-text="暂无计算点位">
            <el-table-column label="设备" min-width="150">
                <template #default="{ row }">{{ row.device_name }}（{{ row.device_code }}）</template>
            </el-table-column>
            <el-table-column prop="code" label="点位编码" min-width="120" />
            <el-table-column prop="name" label="名称" min-width="120" />
            <el-table-column label="加工类型" width="100">
                <template #default="{ row }">
                    <el-tag :type="row.rule_type === 'expression' ? 'primary' : 'success'" size="small">
                        {{ row.rule_type === 'expression' ? '表达式' : '窗口聚合' }}
                    </el-tag>
                </template>
            </el-table-column>
            <el-table-column label="配置" min-width="220" show-overflow-tooltip>
                <template #default="{ row }">{{ ruleSummary(row) }}</template>
            </el-table-column>
            <el-table-column prop="unit" label="单位" width="70" />
            <el-table-column label="最新值" min-width="130">
                <template #default="{ row }">
                    <template v-if="row.latest_value !== null && row.latest_value !== undefined">
                        <span class="value-text">{{ formatValue(row.latest_value) }}</span>
                        <el-tag :type="row.latest_quality === 'good' ? 'success' : 'danger'" size="small" class="ml4">
                            {{ row.latest_quality === 'good' ? '正常' : '异常' }}
                        </el-tag>
                    </template>
                    <span v-else class="muted">暂无数据</span>
                </template>
            </el-table-column>
            <el-table-column label="计算时间" min-width="160">
                <template #default="{ row }">{{ formatDateTime(row.latest_collected_at) || '-' }}</template>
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
                    <el-button link type="primary" @click="openEdit(row)">编辑</el-button>
                    <el-button link type="danger" @click="remove(row)">删除</el-button>
                </template>
            </el-table-column>
        </el-table>

        <el-dialog v-model="formVisible" :title="form.id ? '编辑计算点位' : '新建计算点位'" width="720px">
            <el-form :model="form" label-width="100px">
                <el-form-item label="所属设备" required>
                    <el-select v-model="form.device_id" :disabled="Boolean(form.id)" class="full-width" @change="onDeviceChange">
                        <el-option v-for="dev in devices" :key="dev.id" :label="`${dev.name}（${dev.code}）`" :value="dev.id" />
                    </el-select>
                </el-form-item>
                <el-form-item label="点位编码" required>
                    <el-input v-model="form.code" :disabled="Boolean(form.id)" placeholder="如 power_total（提交自动转小写）" />
                </el-form-item>
                <el-form-item label="点位名称" required>
                    <el-input v-model="form.name" maxlength="120" />
                </el-form-item>
                <el-form-item label="加工类型" required>
                    <el-radio-group v-model="form.rule_type">
                        <el-radio value="expression">表达式计算</el-radio>
                        <el-radio value="window_aggregate">窗口聚合</el-radio>
                    </el-radio-group>
                </el-form-item>

                <template v-if="form.rule_type === 'expression'">
                    <el-form-item label="表达式" required>
                        <el-input v-model="form.expression" type="textarea" :rows="3" placeholder="如 {s7_1.temp_01} * 1.8 + 32" />
                        <div class="hint">
                            支持 + - * / %、括号及 abs/round/ceil/floor/sqrt/pow/min/max；点位引用使用 {endpoint.point} 或 {calc:virtual_code}。
                        </div>
                    </el-form-item>
                    <el-form-item label="插入引用">
                        <div class="ref-list">
                            <el-tag v-for="ref in allRefs" :key="ref.ref" size="small" class="clickable-tag" @click="appendRef(ref.ref)">
                                {{ ref.label }}
                            </el-tag>
                            <span v-if="!allRefs.length" class="muted">当前设备暂无可引用点位</span>
                        </div>
                    </el-form-item>
                </template>

                <template v-else>
                    <el-form-item label="来源点位" required>
                        <el-select v-model="form.window_source" filterable class="full-width" placeholder="选择原始点位">
                            <el-option v-for="ref in rawRefs" :key="ref.ref" :label="ref.label" :value="ref.ref" />
                        </el-select>
                    </el-form-item>
                    <el-form-item label="聚合方式" required>
                        <el-select v-model="form.aggregate_func" class="full-width">
                            <el-option label="平均值 avg" value="avg" />
                            <el-option label="最小值 min" value="min" />
                            <el-option label="最大值 max" value="max" />
                            <el-option label="求和 sum" value="sum" />
                            <el-option label="计数 count" value="count" />
                            <el-option label="最新值 last" value="last" />
                            <el-option label="最早值 first" value="first" />
                        </el-select>
                    </el-form-item>
                    <el-form-item label="窗口(秒)" required>
                        <el-input-number v-model="form.window_seconds" :min="1" :max="2592000" :step="60" />
                        <span class="hint ml8">当前时间往前 N 秒内的历史采集数据</span>
                    </el-form-item>
                </template>

                <el-form-item label="单位">
                    <el-input v-model="form.unit" maxlength="32" placeholder="如 °C / W" />
                </el-form-item>
                <el-form-item v-if="form.id" label="启用">
                    <el-switch v-model="form.is_enabled" active-text="启用" inactive-text="停用" />
                </el-form-item>
            </el-form>
            <template #footer>
                <el-button @click="formVisible = false">取消</el-button>
                <el-button type="primary" :loading="saving" @click="submit">保存</el-button>
            </template>
        </el-dialog>
    </div>
</template>

<script>
import { ElMessage, ElMessageBox } from 'element-plus';
import { useAuthStore } from '@/stores/auth.js';
import {
    createVirtualPoint,
    deleteVirtualPoint,
    getDevice,
    listDevices,
    listProcessingPoints,
    updateVirtualPoint,
} from '@/api/iot';
import { formatDateTime } from '@/utils/format.js';

function emptyForm() {
    return {
        id: null,
        device_id: '',
        code: '',
        name: '',
        rule_type: 'expression',
        expression: '',
        window_source: '',
        aggregate_func: 'avg',
        window_seconds: 300,
        unit: '',
        data_type: 'float32',
        is_enabled: true,
        version: 1,
    };
}

export default {
    name: 'TenantIotProcessing',
    data() {
        return {
            auth: useAuthStore(),
            devices: [],
            filterDeviceId: '',
            items: [],
            loading: false,
            saving: false,
            formVisible: false,
            form: emptyForm(),
            rawRefs: [],
            virtualRefs: [],
        };
    },
    computed: {
        tenantId() {
            return this.auth.currentTenant?.tenant_id ?? this.auth.tenants?.[0]?.id ?? null;
        },
        canManage() {
            return this.auth.permissions.includes('tenant:iot:processing:manage');
        },
        allRefs() {
            return [...this.rawRefs, ...this.virtualRefs];
        },
    },
    mounted() {
        this.loadDevices();
        this.loadItems();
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
        ruleSummary(row) {
            if (row.rule_type === 'window_aggregate') {
                return `${row.aggregate_func}(${row.window_source}, ${row.window_seconds}s)`;
            }
            return row.expression || '-';
        },
        async loadDevices() {
            if (!this.tenantId) return;
            try {
                const response = await listDevices(this.tenantId);
                this.devices = response.data.data.items ?? [];
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '设备加载失败');
            }
        },
        async loadItems() {
            if (!this.tenantId) return;
            this.loading = true;
            try {
                const response = await listProcessingPoints(this.tenantId, {
                    device_id: this.filterDeviceId || undefined,
                });
                const data = response.data.data;
                if (!data.ok) {
                    ElMessage.error(data.error ?? '计算点位加载失败');
                    return;
                }
                this.items = data.items ?? [];
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '计算点位加载失败');
            } finally {
                this.loading = false;
            }
        },
        async loadRefs(deviceId) {
            this.rawRefs = [];
            this.virtualRefs = [];
            if (!deviceId) return;
            try {
                const response = await getDevice(this.tenantId, deviceId);
                const detail = response.data.data.device;
                this.rawRefs = (detail.endpoints ?? []).flatMap((endpoint) =>
                    (endpoint.points ?? []).map((point) => ({
                        ref: `${endpoint.code}.${point.code}`,
                        label: `${endpoint.code}.${point.name}（${point.code}）`,
                    })),
                );
                this.virtualRefs = (detail.virtual_points ?? [])
                    .filter((point) => point.code !== this.form.code)
                    .map((point) => ({
                        ref: `calc:${point.code}`,
                        label: `计算:${point.name}（${point.code}）`,
                    }));
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '设备点位加载失败');
            }
        },
        onDeviceChange(deviceId) {
            this.form.window_source = '';
            this.form.expression = '';
            this.loadRefs(deviceId);
        },
        appendRef(ref) {
            if (this.form.rule_type === 'window_aggregate') {
                this.form.window_source = ref;
                return;
            }
            const current = this.form.expression ?? '';
            const needsSpace = current && !/\s$/.test(current);
            this.form.expression = `${current}${needsSpace ? ' ' : ''}{${ref}}`;
        },
        openCreate() {
            if (!this.devices.length) {
                ElMessage.warning('请先创建设备');
                return;
            }
            this.form = { ...emptyForm(), device_id: this.devices[0].id };
            this.loadRefs(this.form.device_id);
            this.formVisible = true;
        },
        async openEdit(row) {
            this.form = {
                id: row.id,
                device_id: row.device_id,
                code: row.code,
                name: row.name,
                rule_type: row.rule_type,
                expression: row.expression ?? '',
                window_source: row.window_source ?? '',
                aggregate_func: row.aggregate_func ?? 'avg',
                window_seconds: row.window_seconds ?? 300,
                unit: row.unit ?? '',
                data_type: row.data_type ?? 'float32',
                is_enabled: row.is_enabled,
                version: row.version,
            };
            await this.loadRefs(row.device_id);
            this.formVisible = true;
        },
        async submit() {
            const form = this.form;
            const name = String(form.name ?? '').trim();
            const code = form.id ? form.code : String(form.code ?? '').trim().toLowerCase();
            if (!name || !code) {
                ElMessage.warning('请填写点位编码和名称');
                return;
            }
            if (!form.id && !/^[a-z0-9][a-z0-9_-]{1,63}$/.test(code)) {
                ElMessage.warning('点位编码需为小写字母、数字、下划线或连字符，长度 2-64 位');
                return;
            }
            const payload = {
                name,
                rule_type: form.rule_type,
                data_type: form.data_type || 'float32',
                unit: form.unit || null,
            };
            if (form.rule_type === 'expression') {
                if (!String(form.expression ?? '').trim()) {
                    ElMessage.warning('请填写表达式');
                    return;
                }
                payload.expression = form.expression.trim();
            } else {
                if (!form.window_source || !form.aggregate_func || !form.window_seconds) {
                    ElMessage.warning('请选择来源点位、聚合方式和窗口时间');
                    return;
                }
                payload.window_source = form.window_source;
                payload.aggregate_func = form.aggregate_func;
                payload.window_seconds = Number(form.window_seconds);
            }
            this.saving = true;
            try {
                const response = form.id
                    ? await updateVirtualPoint(this.tenantId, form.id, {
                          ...payload,
                          is_enabled: form.is_enabled,
                          version: form.version,
                      })
                    : await createVirtualPoint(this.tenantId, {
                          ...payload,
                          device_id: form.device_id,
                          code,
                          is_enabled: true,
                      });
                const data = response.data.data;
                if (!data.ok) {
                    ElMessage.error(data.error ?? '保存失败');
                    return;
                }
                ElMessage.success('计算点位已保存');
                this.formVisible = false;
                await this.loadItems();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '保存失败');
            } finally {
                this.saving = false;
            }
        },
        async remove(row) {
            try {
                await ElMessageBox.confirm(
                    `确定删除计算点位「${row.name}」吗？其最新值与历史数据将一并删除，引用它的表达式将变为异常。`,
                    '提示',
                    { type: 'warning' },
                );
            } catch {
                return;
            }
            try {
                const response = await deleteVirtualPoint(this.tenantId, row.id, row.version);
                if (!response.data.data.ok) {
                    ElMessage.error(response.data.data.error ?? '删除失败');
                    return;
                }
                ElMessage.success('计算点位已删除');
                await this.loadItems();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '删除失败');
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
.page-actions { display: flex; gap: 8px; align-items: center; }
.device-filter { width: 220px; }
.full-width { width: 100%; }
.value-text { font-weight: 600; color: #1f2d3d; }
.ml4 { margin-left: 4px; }
.ml8 { margin-left: 8px; }
.muted { color: #909399; font-size: 12px; }
.hint { margin-top: 6px; font-size: 12px; color: #909399; line-height: 1.5; }
.ref-list { display: flex; flex-wrap: wrap; gap: 6px; max-height: 120px; overflow-y: auto; }
.clickable-tag { cursor: pointer; }
</style>
