<template>
    <div class="iot-page">
        <div class="page-head">
            <div>
                <h2>网关管理</h2>
                <p>网关对应租户本地部署的独立 Agent；注册码一次性使用，Agent 通过网关 Token 拉取配置并上报数据。</p>
            </div>
            <div class="page-actions">
                <el-button @click="load">刷新</el-button>
                <el-button v-if="canManage" type="primary" @click="openCreate">新建网关</el-button>
            </div>
        </div>

        <el-table :data="items" v-loading="loading" size="small">
            <el-table-column prop="code" label="网关编码" min-width="150" />
            <el-table-column prop="name" label="名称" min-width="150" />
            <el-table-column label="接入状态" width="110">
                <template #default="{ row }">
                    <el-tag v-if="!row.is_enabled" type="info" size="small">已停用</el-tag>
                    <el-tag v-else-if="!row.registered" type="warning" size="small">待注册</el-tag>
                    <el-tag v-else-if="row.online" type="success" size="small">在线</el-tag>
                    <el-tag v-else type="danger" size="small">离线</el-tag>
                </template>
            </el-table-column>
            <el-table-column label="配置同步" width="150">
                <template #default="{ row }">
                    <el-tag :type="syncTagType(row.last_sync_status)" size="small">
                        {{ syncLabel(row.last_sync_status) }}
                    </el-tag>
                    <span class="version-text">{{ row.applied_config_version }} / {{ row.desired_config_version }}</span>
                </template>
            </el-table-column>
            <el-table-column label="Agent / Node-RED" min-width="160">
                <template #default="{ row }">
                    <div>{{ row.agent_version || '-' }}</div>
                    <div class="sub-text">NR {{ row.node_red_version || '-' }} · {{ row.node_red_status || '-' }}</div>
                </template>
            </el-table-column>
            <el-table-column label="最后心跳" min-width="160">
                <template #default="{ row }">{{ formatDateTime(row.last_seen_at) || '-' }}</template>
            </el-table-column>
            <el-table-column label="同步错误" min-width="180" show-overflow-tooltip>
                <template #default="{ row }">{{ row.last_sync_error || '-' }}</template>
            </el-table-column>
            <el-table-column label="操作" width="330" fixed="right">
                <template #default="{ row }">
                    <el-button v-if="canManage" link type="primary" @click="openEdit(row)">编辑</el-button>
                    <el-button v-if="canManage" link type="primary" @click="regenerateEnrollment(row)">
                        注册码
                    </el-button>
                    <el-button v-if="canManage && row.registered" link type="warning" @click="revokeToken(row)">
                        吊销 Token
                    </el-button>
                    <el-button v-if="canManage" link type="danger" @click="remove(row)">删除</el-button>
                </template>
            </el-table-column>
        </el-table>

        <el-dialog v-model="formVisible" :title="formMode === 'create' ? '新建网关' : '编辑网关'" width="520px">
            <el-form :model="form" label-width="90px">
                <el-form-item label="网关编码" required>
                    <el-input v-model="form.code" :disabled="formMode === 'edit'" placeholder="如 local-test（提交自动转小写）" />
                </el-form-item>
                <el-form-item label="名称" required>
                    <el-input v-model="form.name" maxlength="120" />
                </el-form-item>
                <el-form-item label="描述">
                    <el-input v-model="form.description" type="textarea" :rows="2" maxlength="500" />
                </el-form-item>
                <el-form-item v-if="formMode === 'edit'" label="启用">
                    <el-switch v-model="form.is_enabled" active-text="启用" inactive-text="停用" />
                </el-form-item>
            </el-form>
            <template #footer>
                <el-button @click="formVisible = false">取消</el-button>
                <el-button type="primary" :loading="saving" @click="submit">保存</el-button>
            </template>
        </el-dialog>

        <el-dialog v-model="enrollmentVisible" title="Agent 注册码" width="560px">
            <el-alert
                type="warning"
                :closable="false"
                title="注册码仅显示一次，请复制到租户本地 Agent 配置中；注册成功后自动失效。"
                show-icon
            />
            <el-descriptions :column="1" border size="small" class="enrollment-info">
                <el-descriptions-item label="网关编码">{{ enrollment.gateway_code }}</el-descriptions-item>
                <el-descriptions-item label="注册码">
                    <code class="enrollment-code">{{ enrollment.code }}</code>
                    <el-button link type="primary" size="small" @click="copy(enrollment.code)">复制</el-button>
                </el-descriptions-item>
                <el-descriptions-item label="过期时间">{{ formatDateTime(enrollment.expires_at) }}</el-descriptions-item>
                <el-descriptions-item label="云端地址">http://127.0.0.1:3000</el-descriptions-item>
                <el-descriptions-item label="本机采集入口">http://127.0.0.1:1881/ingest</el-descriptions-item>
            </el-descriptions>
            <pre class="config-example">{{ enrollmentExample }}</pre>
        </el-dialog>
    </div>
</template>

<script>
import { ElMessage, ElMessageBox } from 'element-plus';
import { useAuthStore } from '@/stores/auth.js';
import {
    createGateway,
    deleteGateway,
    issueEnrollmentCode,
    listGateways,
    revokeGatewayToken,
    updateGateway,
} from '@/api/iot';
import { formatDateTime } from '@/utils/format.js';

function emptyForm() {
    return {
        id: null,
        code: '',
        name: '',
        description: '',
        is_enabled: true,
        version: 1,
    };
}

export default {
    name: 'TenantIotGateways',
    data() {
        return {
            auth: useAuthStore(),
            items: [],
            loading: false,
            saving: false,
            formVisible: false,
            formMode: 'create',
            form: emptyForm(),
            enrollmentVisible: false,
            enrollment: { gateway_code: '', code: '', expires_at: '' },
        };
    },
    computed: {
        tenantId() {
            return this.auth.currentTenant?.tenant_id ?? this.auth.tenants?.[0]?.id ?? null;
        },
        canManage() {
            return this.auth.permissions.includes('tenant:iot:manage');
        },
        enrollmentExample() {
            return JSON.stringify(
                {
                    cloudUrl: 'http://127.0.0.1:3000',
                    enrollmentCode: this.enrollment.code,
                    nodeRedUrl: 'http://127.0.0.1:1880',
                    ingestHost: '127.0.0.1',
                    ingestPort: 1881,
                },
                null,
                2,
            );
        },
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
            if (!this.tenantId) return;
            this.loading = true;
            try {
                const response = await listGateways(this.tenantId);
                const data = response.data.data;
                if (!data.ok) {
                    ElMessage.error(data.error ?? '网关加载失败');
                    return;
                }
                this.items = data.items ?? [];
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '网关加载失败');
            } finally {
                this.loading = false;
            }
        },
        openCreate() {
            this.formMode = 'create';
            this.form = emptyForm();
            this.formVisible = true;
        },
        openEdit(row) {
            this.formMode = 'edit';
            this.form = {
                id: row.id,
                code: row.code,
                name: row.name,
                description: row.description ?? '',
                is_enabled: row.is_enabled,
                version: row.version,
            };
            this.formVisible = true;
        },
        async submit() {
            const code = String(this.form.code ?? '').trim().toLowerCase();
            const name = String(this.form.name ?? '').trim();
            if (!code || !name) {
                ElMessage.warning('请填写网关编码和名称');
                return;
            }
            if (!/^[a-z0-9][a-z0-9_-]{1,63}$/.test(code)) {
                ElMessage.warning('网关编码需为小写字母、数字、下划线或连字符，长度 2-64 位');
                return;
            }
            this.form.code = code;
            this.form.name = name;
            this.saving = true;
            try {
                const response =
                    this.formMode === 'create'
                        ? await createGateway(this.tenantId, {
                              code: this.form.code,
                              name: this.form.name,
                              description: this.form.description || null,
                          })
                        : await updateGateway(this.tenantId, this.form.id, {
                              name: this.form.name,
                              description: this.form.description || null,
                              is_enabled: this.form.is_enabled,
                              version: this.form.version,
                          });
                const data = response.data.data;
                if (!data.ok) {
                    ElMessage.error(data.error ?? '保存失败');
                    return;
                }
                ElMessage.success('已保存');
                this.formVisible = false;
                if (this.formMode === 'create' && data.enrollment_code) {
                    this.showEnrollment(data.gateway, data.enrollment_code, data.enrollment_expires_at);
                }
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '保存失败');
            } finally {
                this.saving = false;
            }
        },
        showEnrollment(gateway, code, expiresAt) {
            this.enrollment = {
                gateway_code: gateway?.code ?? '',
                code,
                expires_at: expiresAt ?? gateway?.enrollment_expires_at ?? '',
            };
            this.enrollmentVisible = true;
        },
        async regenerateEnrollment(row) {
            try {
                await ElMessageBox.confirm(
                    `为网关「${row.name}」生成新的注册码？旧注册码将立即失效。`,
                    '提示',
                    { type: 'warning' },
                );
            } catch {
                return;
            }
            try {
                const response = await issueEnrollmentCode(this.tenantId, row.id, row.version);
                const data = response.data.data;
                if (!data.ok) {
                    ElMessage.error(data.error ?? '生成失败');
                    return;
                }
                this.showEnrollment(data.gateway, data.enrollment_code, data.enrollment_expires_at);
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '生成失败');
            }
        },
        async revokeToken(row) {
            try {
                await ElMessageBox.confirm(
                    `吊销网关「${row.name}」的 Token 后，本地 Agent 将无法继续拉取配置或上报数据。`,
                    '提示',
                    { type: 'warning' },
                );
            } catch {
                return;
            }
            try {
                const response = await revokeGatewayToken(this.tenantId, row.id, row.version);
                const data = response.data.data;
                if (!data.ok) {
                    ElMessage.error(data.error ?? '吊销失败');
                    return;
                }
                ElMessage.success('Token 已吊销');
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '吊销失败');
            }
        },
        async remove(row) {
            try {
                await ElMessageBox.confirm(`确定删除网关「${row.name}」吗？`, '提示', {
                    type: 'warning',
                });
            } catch {
                return;
            }
            try {
                const response = await deleteGateway(this.tenantId, row.id, row.version);
                const data = response.data.data;
                if (!data.ok) {
                    ElMessage.error(data.error ?? '删除失败');
                    return;
                }
                ElMessage.success('网关已删除');
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '删除失败');
            }
        },
        async copy(value) {
            try {
                await navigator.clipboard.writeText(value);
                ElMessage.success('已复制');
            } catch {
                ElMessage.warning('复制失败，请手动复制');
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
.version-text { margin-left: 6px; font-size: 12px; color: #909399; }
.sub-text { margin-top: 2px; font-size: 12px; color: #909399; }
.enrollment-info { margin: 14px 0; }
.enrollment-code { padding: 2px 6px; border-radius: 4px; background: #f5f7fa; font-family: Consolas, monospace; word-break: break-all; }
.config-example { margin: 0; padding: 12px; border-radius: 6px; background: #f5f7fa; font-size: 12px; line-height: 1.6; overflow: auto; }
</style>
