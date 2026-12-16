<template>
    <div class="iot-page">
        <div class="page-head">
            <div>
                <h2>设备管理</h2>
                <p>一个设备可配置多个 S7 / Modbus TCP 协议端点；每个端点自动绑定内置受管流程模板，并维护各自的数据点。</p>
            </div>
            <div class="page-actions">
                <el-button @click="loadDevices">刷新</el-button>
                <el-button v-if="canManage" type="primary" @click="openCreateDevice">新建设备</el-button>
            </div>
        </div>

        <div class="toolbar">
            <el-select
                v-model="filterTagId"
                clearable
                filterable
                placeholder="按标签筛选设备"
                class="tag-filter"
                @change="loadDevices"
            >
                <el-option-group
                    v-for="dim in enabledTagDimensions"
                    :key="dim.id"
                    :label="dim.name"
                >
                    <el-option
                        v-for="opt in enabledOptions(dim)"
                        :key="opt.id"
                        :label="`${dim.name}：${opt.name}`"
                        :value="opt.id"
                    />
                </el-option-group>
            </el-select>
        </div>

        <el-table :data="devices" v-loading="loading" size="small">
            <el-table-column prop="gateway_code" label="网关" min-width="140" />
            <el-table-column prop="code" label="设备编码" min-width="150" />
            <el-table-column prop="name" label="设备名称" min-width="160" />
            <el-table-column label="标签" min-width="190">
                <template #default="{ row }">
                    <template v-if="row.tags?.length">
                        <el-tag
                            v-for="tag in row.tags"
                            :key="tag.option_id"
                            size="small"
                            class="device-tag"
                            :title="tag.dimension_name"
                        >
                            {{ tag.option_name }}
                        </el-tag>
                    </template>
                    <span v-else class="muted">-</span>
                </template>
            </el-table-column>
            <el-table-column prop="endpoint_count" label="端点数" width="80" />
            <el-table-column prop="point_count" label="数据点" width="80" />
            <el-table-column label="状态" width="80">
                <template #default="{ row }">
                    <el-tag :type="row.is_enabled ? 'success' : 'info'" size="small">
                        {{ row.is_enabled ? '启用' : '停用' }}
                    </el-tag>
                </template>
            </el-table-column>
            <el-table-column label="操作" width="220" fixed="right">
                <template #default="{ row }">
                    <el-button link type="primary" @click="openDetail(row.id)">配置点位</el-button>
                    <el-button v-if="canManage" link type="primary" @click="openEditDevice(row)">编辑</el-button>
                    <el-button v-if="canManage" link type="danger" @click="removeDevice(row)">删除</el-button>
                </template>
            </el-table-column>
        </el-table>

        <el-dialog v-model="deviceFormVisible" :title="deviceFormMode === 'create' ? '新建设备' : '编辑设备'" width="520px">
            <el-form :model="deviceForm" label-width="90px">
                <el-form-item label="所属网关" required>
                    <el-select v-model="deviceForm.gateway_id" :disabled="deviceFormMode === 'edit'" placeholder="请选择网关" class="full-width">
                        <el-option v-for="gw in gateways" :key="gw.id" :label="`${gw.name}（${gw.code}）`" :value="gw.id" />
                    </el-select>
                </el-form-item>
                <el-form-item label="设备编码" required>
                    <el-input v-model="deviceForm.code" :disabled="deviceFormMode === 'edit'" placeholder="如 plc-01（提交自动转小写）" />
                </el-form-item>
                <el-form-item label="设备名称" required>
                    <el-input v-model="deviceForm.name" maxlength="120" />
                </el-form-item>
                <el-form-item label="描述">
                    <el-input v-model="deviceForm.description" type="textarea" :rows="2" maxlength="500" />
                </el-form-item>
                <el-form-item
                    v-for="dim in enabledTagDimensions"
                    :key="dim.id"
                    :label="dim.name"
                >
                    <el-select
                        v-model="tagSelections[dim.id]"
                        :multiple="dim.allow_multiple"
                        clearable
                        collapse-tags
                        collapse-tags-tooltip
                        :placeholder="`选择${dim.name}`"
                        class="full-width"
                    >
                        <el-option
                            v-for="opt in enabledOptions(dim)"
                            :key="opt.id"
                            :label="opt.name"
                            :value="opt.id"
                        />
                    </el-select>
                </el-form-item>
                <el-form-item v-if="deviceFormMode === 'edit'" label="启用">
                    <el-switch v-model="deviceForm.is_enabled" active-text="启用" inactive-text="停用" />
                </el-form-item>
            </el-form>
            <template #footer>
                <el-button @click="deviceFormVisible = false">取消</el-button>
                <el-button type="primary" :loading="saving" @click="submitDevice">保存</el-button>
            </template>
        </el-dialog>

        <el-drawer v-model="detailVisible" title="设备配置" size="920px">
            <div v-if="detail" class="detail-wrap">
                <div class="detail-head">
                    <el-descriptions :column="3" border size="small">
                        <el-descriptions-item label="设备">{{ detail.name }}（{{ detail.code }}）</el-descriptions-item>
                        <el-descriptions-item label="网关">{{ detail.gateway_name }}（{{ detail.gateway_code }}）</el-descriptions-item>
                        <el-descriptions-item label="状态">{{ detail.is_enabled ? '启用' : '停用' }}</el-descriptions-item>
                    </el-descriptions>
                    <div v-if="detail.tags?.length" class="detail-tags">
                        <span class="muted">设备标签：</span>
                        <el-tag
                            v-for="tag in detail.tags"
                            :key="tag.option_id"
                            size="small"
                            class="device-tag"
                        >
                            {{ tag.dimension_name }}：{{ tag.option_name }}
                        </el-tag>
                    </div>
                    <div class="detail-actions">
                        <el-button size="small" @click="reloadDetail">刷新</el-button>
                        <el-button v-if="canManage" size="small" type="primary" @click="openCreateEndpoint">新增协议端点</el-button>
                    </div>
                </div>

                <div v-if="!detail.endpoints?.length" class="empty">暂无协议端点，请先新增 S7 或 Modbus TCP 端点。</div>

                <el-collapse v-model="activeEndpoint" accordion>
                    <el-collapse-item v-for="endpoint in detail.endpoints" :key="endpoint.id" :name="endpoint.id">
                        <template #title>
                            <div class="endpoint-title">
                                <el-tag :type="endpoint.protocol === 's7' ? 'primary' : 'success'" size="small">
                                    {{ protocolLabel(endpoint.protocol) }}
                                </el-tag>
                                <strong>{{ endpoint.name }}</strong>
                                <span class="muted">{{ endpoint.code }} · {{ endpoint.host }}:{{ endpoint.port }}</span>
                                <el-tag :type="endpoint.is_enabled ? 'success' : 'info'" size="small">
                                    {{ endpoint.is_enabled ? '启用' : '停用' }}
                                </el-tag>
                                <el-tag
                                    v-if="endpoint.is_enabled"
                                    :type="endpointStatusTag(endpoint.runtime_status)"
                                    size="small"
                                >
                                    {{ endpointStatusLabel(endpoint.runtime_status) }}
                                </el-tag>
                                <span v-if="!endpoint.flow_binding" class="warn">未绑定流程</span>
                                <span v-else class="muted">流程 {{ endpoint.flow_binding.flow_key }}</span>
                            </div>
                        </template>
                        <div class="endpoint-body">
                            <el-descriptions :column="4" border size="small">
                                <el-descriptions-item label="地址">{{ endpoint.host }}:{{ endpoint.port }}</el-descriptions-item>
                                <el-descriptions-item label="采样周期">{{ endpoint.poll_interval_ms }} ms</el-descriptions-item>
                                <el-descriptions-item label="超时">{{ endpoint.timeout_ms }} ms</el-descriptions-item>
                                <el-descriptions-item label="协议参数">{{ endpointParamsText(endpoint) }}</el-descriptions-item>
                                <el-descriptions-item label="连通状态">
                                    <el-tag :type="endpointStatusTag(endpoint.runtime_status)" size="small">
                                        {{ endpointStatusLabel(endpoint.runtime_status) }}
                                    </el-tag>
                                    <span v-if="endpoint.last_status_at" class="muted status-time">
                                        {{ formatDateTime(endpoint.last_status_at) }}
                                        <template v-if="endpoint.last_status_latency_ms != null">
                                            · {{ endpoint.last_status_latency_ms }}ms
                                        </template>
                                    </span>
                                </el-descriptions-item>
                                <el-descriptions-item label="受管流程" :span="2">
                                    {{ endpoint.flow_binding?.template_key || '-' }} / {{ endpoint.flow_binding?.flow_key || '-' }}
                                </el-descriptions-item>
                                <el-descriptions-item label="数据点数量">{{ endpoint.points?.length ?? 0 }}</el-descriptions-item>
                                <el-descriptions-item label="检测错误" :span="4">
                                    {{ endpoint.last_status_error || '-' }}
                                </el-descriptions-item>
                            </el-descriptions>
                            <div class="point-actions">
                                <el-button v-if="canManage" size="small" @click="openEditEndpoint(endpoint)">编辑端点</el-button>
                                <el-button v-if="canManage" size="small" type="danger" plain @click="removeEndpoint(endpoint)">删除端点</el-button>
                                <el-button v-if="canManage" size="small" type="primary" @click="openCreatePoint(endpoint)">新增数据点</el-button>
                            </div>
                            <el-table :data="endpoint.points ?? []" size="small">
                                <el-table-column prop="code" label="点位编码" min-width="120" />
                                <el-table-column prop="name" label="名称" min-width="120" />
                                <el-table-column prop="address" label="地址" min-width="110" />
                                <el-table-column label="类型" min-width="150">
                                    <template #default="{ row }">
                                        {{ pointTypeText(endpoint.protocol, row) }}
                                    </template>
                                </el-table-column>
                                <el-table-column prop="unit" label="单位" width="70" />
                                <el-table-column prop="scale_factor" label="缩放" width="80" />
                                <el-table-column label="字节序" min-width="130">
                                    <template #default="{ row }">{{ byteOrderLabel(row.byte_order) }}</template>
                                </el-table-column>
                                <el-table-column label="周期(ms)" width="90">
                                    <template #default="{ row }">{{ row.sample_interval_ms ?? '继承' }}</template>
                                </el-table-column>
                                <el-table-column label="状态" width="70">
                                    <template #default="{ row }">
                                        <el-tag :type="row.is_enabled ? 'success' : 'info'" size="small">
                                            {{ row.is_enabled ? '启用' : '停用' }}
                                        </el-tag>
                                    </template>
                                </el-table-column>
                                <el-table-column v-if="canManage" label="操作" width="130" fixed="right">
                                    <template #default="{ row }">
                                        <el-button link type="primary" @click="openEditPoint(endpoint, row)">编辑</el-button>
                                        <el-button link type="danger" @click="removePoint(row)">删除</el-button>
                                    </template>
                                </el-table-column>
                            </el-table>
                        </div>
                    </el-collapse-item>
                </el-collapse>
            </div>
        </el-drawer>

        <el-dialog v-model="endpointFormVisible" :title="endpointFormMode === 'create' ? '新增协议端点' : '编辑协议端点'" width="580px">
            <el-form :model="endpointForm" label-width="100px">
                <el-form-item label="端点编码" required>
                    <el-input v-model="endpointForm.code" :disabled="endpointFormMode === 'edit'" placeholder="如 s7_1 / mb_1（提交自动转小写）" />
                </el-form-item>
                <el-form-item label="名称" required>
                    <el-input v-model="endpointForm.name" maxlength="120" />
                </el-form-item>
                <el-form-item label="协议" required>
                    <el-select v-model="endpointForm.protocol" :disabled="endpointFormMode === 'edit'" class="full-width" @change="onProtocolChange">
                        <el-option label="S7" value="s7" />
                        <el-option label="Modbus TCP" value="modbus_tcp" />
                    </el-select>
                </el-form-item>
                <el-form-item label="IP / 主机" required>
                    <el-input v-model="endpointForm.host" placeholder="127.0.0.1" />
                </el-form-item>
                <el-form-item label="端口" required>
                    <el-input-number v-model="endpointForm.port" :min="1" :max="65535" />
                </el-form-item>
                <el-form-item label="采样周期(ms)" required>
                    <el-input-number v-model="endpointForm.poll_interval_ms" :min="100" :max="3600000" :step="500" />
                </el-form-item>
                <el-form-item label="超时(ms)" required>
                    <el-input-number v-model="endpointForm.timeout_ms" :min="100" :max="60000" :step="500" />
                </el-form-item>
                <template v-if="endpointForm.protocol === 's7'">
                    <el-form-item label="Rack">
                        <el-input-number v-model="endpointForm.rack" :min="0" :max="7" />
                    </el-form-item>
                    <el-form-item label="Slot">
                        <el-input-number v-model="endpointForm.slot" :min="0" :max="31" />
                    </el-form-item>
                </template>
                <template v-else>
                    <el-form-item label="Unit ID">
                        <el-input-number v-model="endpointForm.unit_id" :min="0" :max="255" />
                    </el-form-item>
                    <el-form-item label="命令间隔(ms)">
                        <el-input-number v-model="endpointForm.command_delay" :min="0" :max="9999" />
                    </el-form-item>
                </template>
                <el-form-item v-if="endpointFormMode === 'edit'" label="启用">
                    <el-switch v-model="endpointForm.is_enabled" active-text="启用" inactive-text="停用" />
                </el-form-item>
            </el-form>
            <template #footer>
                <el-button @click="endpointFormVisible = false">取消</el-button>
                <el-button type="primary" :loading="saving" @click="submitEndpoint">保存</el-button>
            </template>
        </el-dialog>

        <el-dialog v-model="pointFormVisible" :title="pointFormMode === 'create' ? '新增数据点' : '编辑数据点'" width="640px">
            <el-form :model="pointForm" label-width="110px">
                <el-form-item label="点位编码" required>
                    <el-input v-model="pointForm.code" :disabled="pointFormMode === 'edit'" placeholder="如 temp_01（提交自动转小写）" />
                </el-form-item>
                <el-form-item label="名称" required>
                    <el-input v-model="pointForm.name" maxlength="120" />
                </el-form-item>
                <el-form-item label="PLC 地址" required>
                    <el-input v-model="pointForm.address" :placeholder="pointEndpointProtocol === 's7' ? '如 DB1,REAL0' : '如 0'" />
                </el-form-item>
                <template v-if="pointEndpointProtocol === 'modbus_tcp'">
                    <el-form-item label="寄存器类型" required>
                        <el-select v-model="pointForm.register_type" class="full-width">
                            <el-option label=" Holding Register (FC3)" value="holding_register" />
                            <el-option label="Input Register (FC4)" value="input_register" />
                            <el-option label="Coil (FC1)" value="coil" />
                            <el-option label="Discrete Input (FC2)" value="discrete_input" />
                        </el-select>
                    </el-form-item>
                    <el-form-item label="寄存器数量">
                        <el-input-number v-model="pointForm.quantity" :min="1" :max="125" />
                    </el-form-item>
                </template>
                <el-form-item label="数据类型" required>
                    <el-select v-model="pointForm.data_type" class="full-width">
                        <el-option label="布尔 bool" value="bool" />
                        <el-option label="16 位有符号 int16" value="int16" />
                        <el-option label="16 位无符号 uint16" value="uint16" />
                        <el-option label="32 位有符号 int32" value="int32" />
                        <el-option label="32 位无符号 uint32" value="uint32" />
                        <el-option label="32 位浮点 float32" value="float32" />
                    </el-select>
                </el-form-item>
                <el-form-item label="单位">
                    <el-input v-model="pointForm.unit" maxlength="32" placeholder="如 °C / V" />
                </el-form-item>
                <el-form-item label="缩放系数">
                    <el-input-number v-model="pointForm.scale_factor" :precision="6" :step="0.1" />
                </el-form-item>
                <el-form-item label="字节序">
                    <el-select v-model="pointForm.byte_order" class="full-width">
                        <el-option label="大端 ABCD (big_endian)" value="big_endian" />
                        <el-option label="小端 DCBA (little_endian)" value="little_endian" />
                        <el-option label="字内字节交换 BADC (big_endian_byte_swap)" value="big_endian_byte_swap" />
                        <el-option label="字交换 CDAB (little_endian_byte_swap)" value="little_endian_byte_swap" />
                    </el-select>
                </el-form-item>
                <el-form-item label="独立周期(ms)">
                    <el-input-number v-model="pointForm.sample_interval_ms" :min="100" :max="3600000" :step="500" placeholder="留空继承端点" />
                    <span class="hint">留空继承端点采样周期</span>
                </el-form-item>
                <el-form-item v-if="pointFormMode === 'edit'" label="启用">
                    <el-switch v-model="pointForm.is_enabled" active-text="启用" inactive-text="停用" />
                </el-form-item>
            </el-form>
            <template #footer>
                <el-button @click="pointFormVisible = false">取消</el-button>
                <el-button type="primary" :loading="saving" @click="submitPoint">保存</el-button>
            </template>
        </el-dialog>
    </div>
</template>

<script>
import { ElMessage, ElMessageBox } from 'element-plus';
import { useAuthStore } from '@/stores/auth.js';
import {
    createDevice,
    createEndpoint,
    createPoint,
    deleteDevice,
    deleteEndpoint,
    deletePoint,
    getDevice,
    listDevices,
    listGateways,
    listTags,
    setDeviceTags,
    updateDevice,
    updateEndpoint,
    updatePoint,
} from '@/api/iot';
import { formatDateTime } from '@/utils/format.js';

function emptyDeviceForm() {
    return {
        id: null,
        gateway_id: '',
        code: '',
        name: '',
        description: '',
        is_enabled: true,
        version: 1,
    };
}

function emptyEndpointForm() {
    return {
        id: null,
        code: '',
        name: '',
        protocol: 's7',
        host: '',
        port: 102,
        poll_interval_ms: 1000,
        timeout_ms: 2000,
        rack: 0,
        slot: 1,
        unit_id: 1,
        command_delay: 1,
        is_enabled: true,
        version: 1,
    };
}

function emptyPointForm() {
    return {
        id: null,
        code: '',
        name: '',
        address: '',
        register_type: 'holding_register',
        data_type: 'float32',
        quantity: 2,
        unit: '',
        scale_factor: 1,
        byte_order: 'big_endian',
        sample_interval_ms: null,
        is_enabled: true,
        version: 1,
    };
}

export default {
    name: 'TenantIotDevices',
    data() {
        return {
            auth: useAuthStore(),
            gateways: [],
            devices: [],
            tagDimensions: [],
            filterTagId: '',
            tagSelections: {},
            loading: false,
            saving: false,
            deviceFormVisible: false,
            deviceFormMode: 'create',
            deviceForm: emptyDeviceForm(),
            detailVisible: false,
            detail: null,
            activeEndpoint: '',
            endpointFormVisible: false,
            endpointFormMode: 'create',
            endpointForm: emptyEndpointForm(),
            pointFormVisible: false,
            pointFormMode: 'create',
            pointForm: emptyPointForm(),
            pointEndpointProtocol: 's7',
            pointEndpointId: null,
            currentDeviceTags: [],
        };
    },
    computed: {
        tenantId() {
            return this.auth.currentTenant?.tenant_id ?? this.auth.tenants?.[0]?.id ?? null;
        },
        canManage() {
            return this.auth.permissions.includes('tenant:iot:manage');
        },
        enabledTagDimensions() {
            return this.tagDimensions.filter(
                (dim) => dim.is_enabled && (dim.options ?? []).some((opt) => opt.is_enabled),
            );
        },
    },
    mounted() {
        this.loadGateways();
        this.loadTags();
        this.loadDevices();
    },
    methods: {
        formatDateTime,
        enabledOptions(dim) {
            return (dim.options ?? []).filter((opt) => opt.is_enabled);
        },
        resetTagSelections(tags = []) {
            const next = {};
            for (const dim of this.enabledTagDimensions) {
                const selected = tags
                    .filter((tag) => tag.dimension_id === dim.id)
                    .map((tag) => tag.option_id)
                    .filter((id) => this.enabledOptions(dim).some((opt) => opt.id === id));
                next[dim.id] = dim.allow_multiple ? selected : selected[0] ?? '';
            }
            this.tagSelections = next;
        },
        collectTagIds() {
            const ids = [];
            for (const dim of this.enabledTagDimensions) {
                const value = this.tagSelections[dim.id];
                if (Array.isArray(value)) ids.push(...value);
                else if (value) ids.push(value);
            }
            return [...new Set(ids)];
        },
        async loadTags() {
            if (!this.tenantId) return;
            try {
                const response = await listTags(this.tenantId);
                const data = response.data.data;
                if (data.ok) {
                    this.tagDimensions = data.dimensions ?? [];
                    if (this.deviceFormVisible) {
                        this.resetTagSelections(this.currentDeviceTags ?? []);
                    }
                }
            } catch {
                // 标签加载失败不阻断设备列表。
            }
        },
        protocolLabel(protocol) {
            return protocol === 's7' ? 'S7' : 'Modbus TCP';
        },
        endpointStatusLabel(status) {
            return { online: '在线', offline: '离线', unknown: '未知' }[status] ?? '未知';
        },
        endpointStatusTag(status) {
            return { online: 'success', offline: 'danger', unknown: 'info' }[status] ?? 'info';
        },
        byteOrderLabel(value) {
            return (
                {
                    big_endian: 'ABCD',
                    little_endian: 'DCBA',
                    big_endian_byte_swap: 'BADC',
                    little_endian_byte_swap: 'CDAB',
                }[value] ?? value
            );
        },
        registerTypeLabel(value) {
            return (
                {
                    holding_register: 'HoldingRegister',
                    input_register: 'InputRegister',
                    coil: 'Coil',
                    discrete_input: 'DiscreteInput',
                }[value] ?? value
            );
        },
        pointTypeText(protocol, point) {
            if (protocol === 'modbus_tcp') {
                return `${this.registerTypeLabel(point.register_type)} / ${point.data_type} × ${point.quantity}`;
            }
            return point.data_type;
        },
        endpointParamsText(endpoint) {
            const params = endpoint.params ?? {};
            if (endpoint.protocol === 's7') {
                return `Rack ${params.rack ?? 0} / Slot ${params.slot ?? 1}`;
            }
            return `Unit ${params.unit_id ?? 1} / 间隔 ${params.command_delay ?? 1}ms`;
        },
        async loadGateways() {
            if (!this.tenantId) return;
            try {
                const response = await listGateways(this.tenantId);
                this.gateways = response.data.data.items ?? [];
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '网关加载失败');
            }
        },
        async loadDevices() {
            if (!this.tenantId) return;
            this.loading = true;
            try {
                const response = await listDevices(this.tenantId, {
                    tag_id: this.filterTagId || undefined,
                });
                const data = response.data.data;
                if (!data.ok) {
                    ElMessage.error(data.error ?? '设备加载失败');
                    return;
                }
                this.devices = data.items ?? [];
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '设备加载失败');
            } finally {
                this.loading = false;
            }
        },
        openCreateDevice() {
            if (!this.gateways.length) {
                ElMessage.warning('请先在「网关管理」中创建网关');
                return;
            }
            this.deviceFormMode = 'create';
            this.deviceForm = emptyDeviceForm();
            this.deviceForm.gateway_id = this.gateways[0].id;
            this.currentDeviceTags = [];
            this.resetTagSelections([]);
            this.deviceFormVisible = true;
        },
        openEditDevice(row) {
            this.deviceFormMode = 'edit';
            this.deviceForm = {
                id: row.id,
                gateway_id: row.gateway_id,
                code: row.code,
                name: row.name,
                description: row.description ?? '',
                is_enabled: row.is_enabled,
                version: row.version,
            };
            this.currentDeviceTags = row.tags ?? [];
            this.resetTagSelections(this.currentDeviceTags);
            this.deviceFormVisible = true;
        },
        normalizeCode(value) {
            return String(value ?? '').trim().toLowerCase();
        },
        isCodeValid(code) {
            return /^[a-z0-9][a-z0-9_-]{1,63}$/.test(code);
        },
        async submitDevice() {
            const code = this.normalizeCode(this.deviceForm.code);
            const name = String(this.deviceForm.name ?? '').trim();
            if (!this.deviceForm.gateway_id || !code || !name) {
                ElMessage.warning('请填写所属网关、设备编码和名称');
                return;
            }
            if (!this.isCodeValid(code)) {
                ElMessage.warning('设备编码需为小写字母、数字、下划线或连字符，长度 2-64 位');
                return;
            }
            this.deviceForm.code = code;
            this.deviceForm.name = name;
            this.saving = true;
            try {
                const response =
                    this.deviceFormMode === 'create'
                        ? await createDevice(this.tenantId, {
                              gateway_id: this.deviceForm.gateway_id,
                              code: this.deviceForm.code,
                              name: this.deviceForm.name,
                              description: this.deviceForm.description || null,
                          })
                        : await updateDevice(this.tenantId, this.deviceForm.id, {
                              name: this.deviceForm.name,
                              description: this.deviceForm.description || null,
                              is_enabled: this.deviceForm.is_enabled,
                              version: this.deviceForm.version,
                          });
                const data = response.data.data;
                if (!data.ok) {
                    ElMessage.error(data.error ?? '保存失败');
                    return;
                }
                const savedDeviceId =
                    this.deviceFormMode === 'create' ? data.device_id : this.deviceForm.id;
                try {
                    const tagResponse = await setDeviceTags(
                        this.tenantId,
                        savedDeviceId,
                        this.collectTagIds(),
                    );
                    if (!tagResponse.data.data.ok) {
                        ElMessage.warning(
                            `设备已保存，但标签保存失败：${tagResponse.data.data.error ?? ''}`,
                        );
                    }
                } catch (tagError) {
                    ElMessage.warning(
                        `设备已保存，但标签保存失败：${tagError.response?.data?.code ?? ''}`,
                    );
                }
                ElMessage.success('已保存');
                this.deviceFormVisible = false;
                await this.loadDevices();
                if (this.detailVisible && this.detail?.id === savedDeviceId) {
                    await this.loadDetail(savedDeviceId);
                }
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '保存失败');
            } finally {
                this.saving = false;
            }
        },
        async removeDevice(row) {
            try {
                await ElMessageBox.confirm(
                    `确定删除设备「${row.name}」吗？其协议端点、数据点和最新值将一并删除。`,
                    '提示',
                    { type: 'warning' },
                );
            } catch {
                return;
            }
            try {
                const response = await deleteDevice(this.tenantId, row.id, row.version);
                const data = response.data.data;
                if (!data.ok) {
                    ElMessage.error(data.error ?? '删除失败');
                    return;
                }
                ElMessage.success('设备已删除');
                await this.loadDevices();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '删除失败');
            }
        },
        async openDetail(deviceId) {
            this.detailVisible = true;
            await this.loadDetail(deviceId);
        },
        async reloadDetail() {
            if (this.detail?.id) await this.loadDetail(this.detail.id);
        },
        async loadDetail(deviceId) {
            try {
                const response = await getDevice(this.tenantId, deviceId);
                const data = response.data.data;
                if (!data.ok) {
                    ElMessage.error(data.error ?? '设备详情加载失败');
                    return;
                }
                this.detail = data.device;
                if (!this.activeEndpoint && this.detail.endpoints?.length) {
                    this.activeEndpoint = this.detail.endpoints[0].id;
                }
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '设备详情加载失败');
            }
        },
        onProtocolChange(protocol) {
            if (protocol === 's7') {
                if (!this.endpointForm.port || this.endpointForm.port === 502) this.endpointForm.port = 102;
            } else if (!this.endpointForm.port || this.endpointForm.port === 102) {
                this.endpointForm.port = 502;
            }
        },
        openCreateEndpoint() {
            this.endpointFormMode = 'create';
            this.endpointForm = emptyEndpointForm();
            this.endpointFormVisible = true;
        },
        openEditEndpoint(endpoint) {
            this.endpointFormMode = 'edit';
            const params = endpoint.params ?? {};
            this.endpointForm = {
                id: endpoint.id,
                code: endpoint.code,
                name: endpoint.name,
                protocol: endpoint.protocol,
                host: endpoint.host,
                port: endpoint.port,
                poll_interval_ms: endpoint.poll_interval_ms,
                timeout_ms: endpoint.timeout_ms,
                rack: params.rack ?? 0,
                slot: params.slot ?? 1,
                unit_id: params.unit_id ?? 1,
                command_delay: params.command_delay ?? 1,
                is_enabled: endpoint.is_enabled,
                version: endpoint.version,
            };
            this.endpointFormVisible = true;
        },
        endpointPayload() {
            const f = this.endpointForm;
            const params =
                f.protocol === 's7'
                    ? { rack: Number(f.rack), slot: Number(f.slot) }
                    : { unit_id: Number(f.unit_id), command_delay: Number(f.command_delay) };
            return {
                name: f.name,
                host: f.host,
                port: Number(f.port),
                poll_interval_ms: Number(f.poll_interval_ms),
                timeout_ms: Number(f.timeout_ms),
                params,
            };
        },
        async submitEndpoint() {
            const f = this.endpointForm;
            if (this.endpointFormMode === 'create') {
                f.code = this.normalizeCode(f.code);
            }
            const name = String(f.name ?? '').trim();
            if (!f.code || !name || !f.host) {
                ElMessage.warning('请填写端点编码、名称和主机地址');
                return;
            }
            if (!this.isCodeValid(f.code)) {
                ElMessage.warning('端点编码需为小写字母、数字、下划线或连字符，长度 2-64 位');
                return;
            }
            f.name = name;
            this.saving = true;
            try {
                const payload = this.endpointPayload();
                const response =
                    this.endpointFormMode === 'create'
                        ? await createEndpoint(this.tenantId, this.detail.id, {
                              ...payload,
                              code: f.code,
                              protocol: f.protocol,
                          })
                        : await updateEndpoint(this.tenantId, f.id, {
                              ...payload,
                              is_enabled: f.is_enabled,
                              version: f.version,
                          });
                const data = response.data.data;
                if (!data.ok) {
                    ElMessage.error(data.error ?? '保存失败');
                    return;
                }
                ElMessage.success('端点已保存，云端配置版本已更新');
                this.endpointFormVisible = false;
                this.activeEndpoint = f.id ?? data.endpoint_id ?? this.activeEndpoint;
                await this.reloadDetail();
                await this.loadDevices();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '保存失败');
            } finally {
                this.saving = false;
            }
        },
        async removeEndpoint(endpoint) {
            try {
                await ElMessageBox.confirm(
                    `确定删除协议端点「${endpoint.name}」吗？其下数据点将一并删除。`,
                    '提示',
                    { type: 'warning' },
                );
            } catch {
                return;
            }
            try {
                const response = await deleteEndpoint(this.tenantId, endpoint.id, endpoint.version);
                const data = response.data.data;
                if (!data.ok) {
                    ElMessage.error(data.error ?? '删除失败');
                    return;
                }
                ElMessage.success('端点已删除');
                if (this.activeEndpoint === endpoint.id) this.activeEndpoint = '';
                await this.reloadDetail();
                await this.loadDevices();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '删除失败');
            }
        },
        openCreatePoint(endpoint) {
            this.pointFormMode = 'create';
            this.pointEndpointProtocol = endpoint.protocol;
            this.pointEndpointId = endpoint.id;
            const form = emptyPointForm();
            if (endpoint.protocol === 's7') {
                form.register_type = null;
                form.quantity = 1;
            }
            this.pointForm = form;
            this.pointFormVisible = true;
        },
        openEditPoint(endpoint, point) {
            this.pointFormMode = 'edit';
            this.pointEndpointProtocol = endpoint.protocol;
            this.pointEndpointId = endpoint.id;
            this.pointForm = {
                id: point.id,
                code: point.code,
                name: point.name,
                address: point.address,
                register_type: point.register_type,
                data_type: point.data_type,
                quantity: point.quantity,
                unit: point.unit ?? '',
                scale_factor: Number(point.scale_factor ?? 1),
                byte_order: point.byte_order,
                sample_interval_ms: point.sample_interval_ms,
                is_enabled: point.is_enabled,
                version: point.version,
            };
            this.pointFormVisible = true;
        },
        pointPayload() {
            const f = this.pointForm;
            return {
                name: f.name,
                address: f.address,
                register_type: this.pointEndpointProtocol === 'modbus_tcp' ? f.register_type : null,
                data_type: f.data_type,
                quantity: this.pointEndpointProtocol === 'modbus_tcp' ? Number(f.quantity) : 1,
                unit: f.unit || null,
                scale_factor: Number(f.scale_factor),
                byte_order: f.byte_order,
                sample_interval_ms: f.sample_interval_ms ? Number(f.sample_interval_ms) : null,
            };
        },
        async submitPoint() {
            const f = this.pointForm;
            if (this.pointFormMode === 'create') {
                f.code = this.normalizeCode(f.code);
            }
            const name = String(f.name ?? '').trim();
            const address = String(f.address ?? '').trim();
            if (!f.code || !name || !address) {
                ElMessage.warning('请填写点位编码、名称和地址');
                return;
            }
            if (!this.isCodeValid(f.code)) {
                ElMessage.warning('点位编码需为小写字母、数字、下划线或连字符，长度 2-64 位');
                return;
            }
            if (this.pointEndpointProtocol === 'modbus_tcp' && !f.register_type) {
                ElMessage.warning('请选择寄存器类型');
                return;
            }
            f.name = name;
            f.address = address;
            this.saving = true;
            try {
                const payload = this.pointPayload();
                const response =
                    this.pointFormMode === 'create'
                        ? await createPoint(this.tenantId, this.pointEndpointId, {
                              ...payload,
                              code: f.code,
                          })
                        : await updatePoint(this.tenantId, f.id, {
                              ...payload,
                              is_enabled: f.is_enabled,
                              version: f.version,
                          });
                const data = response.data.data;
                if (!data.ok) {
                    ElMessage.error(data.error ?? '保存失败');
                    return;
                }
                ElMessage.success('数据点已保存，云端配置版本已更新');
                this.pointFormVisible = false;
                this.activeEndpoint = this.pointEndpointId;
                await this.reloadDetail();
                await this.loadDevices();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '保存失败');
            } finally {
                this.saving = false;
            }
        },
        async removePoint(point) {
            try {
                await ElMessageBox.confirm(`确定删除数据点「${point.name}」吗？`, '提示', {
                    type: 'warning',
                });
            } catch {
                return;
            }
            try {
                const response = await deletePoint(this.tenantId, point.id, point.version);
                const data = response.data.data;
                if (!data.ok) {
                    ElMessage.error(data.error ?? '删除失败');
                    return;
                }
                ElMessage.success('数据点已删除');
                await this.reloadDetail();
                await this.loadDevices();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '删除失败');
            }
        },
    },
};
</script>

<style scoped>
.iot-page { display: flex; flex-direction: column; gap: 16px; }
.page-head { display: flex; justify-content: space-between; align-items: flex-start; }
.page-head h2 { margin: 0; font-size: 20px; color: #1f2d3d; }
.page-head p { margin: 6px 0 0; font-size: 13px; color: #909399; }
.page-actions { display: flex; gap: 8px; }
.full-width { width: 100%; }
.toolbar { display: flex; gap: 8px; align-items: center; }
.tag-filter { width: 260px; }
.device-tag { margin-right: 4px; }
.detail-wrap { display: flex; flex-direction: column; gap: 14px; }
.detail-head { display: flex; flex-direction: column; gap: 10px; }
.detail-tags { display: flex; align-items: center; flex-wrap: wrap; gap: 6px; }
.detail-actions { display: flex; justify-content: flex-end; gap: 8px; }
.endpoint-title { display: flex; align-items: center; gap: 8px; width: 100%; min-width: 0; }
.endpoint-body { display: flex; flex-direction: column; gap: 10px; }
.point-actions { display: flex; gap: 8px; }
.muted { color: #909399; font-size: 12px; }
.status-time { margin-left: 6px; }
.warn { color: #e6a23c; font-size: 12px; }
.hint { margin-left: 8px; color: #909399; font-size: 12px; }
.empty { padding: 24px 0; text-align: center; color: #909399; font-size: 13px; }
</style>
