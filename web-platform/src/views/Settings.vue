<template>
    <div class="settings-page">
        <el-card class="settings-card">
            <template #header>
                <div class="card-title">系统设置</div>
            </template>

            <el-alert
                class="notice"
                type="info"
                :closable="false"
                show-icon
                title="以下为本地界面偏好与会话信息；全局系统参数接口尚未开放，暂不支持服务端持久化。"
            />

            <section class="section">
                <h3 class="section-title">界面偏好</h3>
                <div class="setting-row">
                    <div>
                        <div class="row-title">默认收起侧边栏</div>
                        <div class="row-sub">登录后侧边栏以图标模式展示</div>
                    </div>
                    <el-switch v-model="prefs.sidebarCollapsed" @change="save" />
                </div>
                <div class="setting-row">
                    <div>
                        <div class="row-title">列表每页条数</div>
                        <div class="row-sub">作为租户列表的默认分页大小</div>
                    </div>
                    <el-select v-model="prefs.pageSize" class="size-select" @change="save">
                        <el-option v-for="size in [10, 20, 50, 100]" :key="size" :label="size" :value="size" />
                    </el-select>
                </div>
                <div class="setting-row">
                    <div>
                        <div class="row-title">深色主题</div>
                        <div class="row-sub">与顶栏月亮/太阳按钮同步</div>
                    </div>
                    <el-switch
                        :model-value="prefs.theme === 'dark'"
                        @change="onThemeChange"
                    />
                </div>
                <div class="section-actions">
                    <el-button size="small" @click="reset">恢复默认</el-button>
                </div>
            </section>

            <section class="section">
                <h3 class="section-title">多因素认证（WebAuthn）</h3>
                <el-alert
                    class="notice"
                    type="warning"
                    :closable="false"
                    show-icon
                    title="注册安全密钥后，登录和 5 分钟内高风险操作都需要完成 WebAuthn 验证；平台账号建议至少注册两个密钥。"
                />
                <el-table :data="mfaCredentials" size="small" empty-text="尚未注册安全密钥">
                    <el-table-column prop="label" label="设备名称" min-width="140" />
                    <el-table-column label="注册时间" min-width="160">
                        <template #default="{ row }">{{ formatDateTime(row.created_at) || '-' }}</template>
                    </el-table-column>
                    <el-table-column label="最后使用" min-width="160">
                        <template #default="{ row }">{{ formatDateTime(row.last_used_at) || '-' }}</template>
                    </el-table-column>
                    <el-table-column label="操作" width="90">
                        <template #default="{ row }">
                            <el-button link type="danger" @click="removeCredential(row)">
                                移除
                            </el-button>
                        </template>
                    </el-table-column>
                </el-table>
                <div class="section-actions">
                    <el-button
                        type="primary"
                        size="small"
                        :loading="mfaLoading"
                        @click="addCredential"
                    >
                        添加安全密钥
                    </el-button>
                    <el-button size="small" @click="requestReauth">重新认证</el-button>
                </div>
            </section>

            <section class="section">
                <h3 class="section-title">会话信息</h3>
                <el-descriptions :column="1" border class="session-desc">
                    <el-descriptions-item label="登录受众">{{ auth.audience }}</el-descriptions-item>
                    <el-descriptions-item label="登录状态">
                        <el-tag :type="auth.isAuthenticated ? 'success' : 'info'" size="small">
                            {{ auth.isAuthenticated ? '已登录' : '未登录' }}
                        </el-tag>
                    </el-descriptions-item>
                    <el-descriptions-item label="Access Token 过期时间">
                        {{ formatDateTime(auth.expiresAt) || '-' }}
                    </el-descriptions-item>
                </el-descriptions>
                <div class="section-actions">
                    <el-button size="small" @click="$router.push({ name: 'profile' })">
                        查看个人资料
                    </el-button>
                </div>
            </section>
        </el-card>
    </div>
</template>

<script>
import { ElMessage, ElMessageBox } from 'element-plus';
import { startRegistration } from '@simplewebauthn/browser';
import {
    listMfaCredentials,
    mfaRegisterOptions,
    mfaRegisterVerify,
    revokeMfaCredential,
} from '@/api/auth';
import { useAuthStore } from '@/stores/auth.js';
import { formatDateTime } from '@/utils/format.js';
import { preferences, savePreferences, resetPreferences } from '@/utils/preferences.js';

export default {
    name: 'SettingsView',
    data() {
        return {
            prefs: preferences,
            auth: useAuthStore(),
            mfaCredentials: [],
            mfaLoading: false,
        };
    },
    mounted() {
        this.loadMfa();
    },
    methods: {
        formatDateTime,
        async loadMfa() {
            try {
                const response = await listMfaCredentials();
                this.mfaCredentials = response.data.data.credentials ?? [];
            } catch (error) {
                if (error.response?.data?.code !== 'STALE_CREDENTIAL') {
                    ElMessage.error(error.response?.data?.code ?? '安全密钥加载失败');
                }
            }
        },
        requestReauth() {
            window.dispatchEvent(new CustomEvent('auth:reauth-required'));
        },
        async addCredential() {
            if (this.mfaLoading) return;
            this.mfaLoading = true;
            try {
                const optionsResponse = await mfaRegisterOptions();
                const { mfa_ticket: ticket, options } = optionsResponse.data.data;
                const registration = await startRegistration({ optionsJSON: options });
                let label = '安全密钥';
                try {
                    const { value } = await ElMessageBox.prompt(
                        '请输入设备名称，便于之后识别。',
                        '命名安全密钥',
                        {
                            inputValue: label,
                            inputPattern: /\S+/,
                            inputErrorMessage: '名称不能为空',
                        },
                    );
                    label = value;
                } catch {
                    return;
                }
                await mfaRegisterVerify({
                    mfa_ticket: ticket,
                    response: registration,
                    label,
                });
                ElMessage.success('安全密钥已添加');
                await this.loadMfa();
            } catch (error) {
                const code = error.response?.data?.code;
                ElMessage.error(code ?? '安全密钥注册已取消或不受支持');
            } finally {
                this.mfaLoading = false;
            }
        },
        async removeCredential(row) {
            try {
                await ElMessageBox.confirm(
                    `确定移除安全密钥「${row.label}」吗？`,
                    '提示',
                    { type: 'warning' },
                );
            } catch {
                return;
            }
            try {
                const response = await revokeMfaCredential(row.id);
                if (!response.data.data.ok) {
                    ElMessage.error(response.data.data.error ?? '移除失败');
                    return;
                }
                ElMessage.success('安全密钥已移除');
                await this.loadMfa();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '移除失败');
            }
        },
        onThemeChange(value) {
            this.prefs.theme = value ? 'dark' : 'light';
            this.save();
        },
        save() {
            savePreferences();
            ElMessage.success('偏好已保存');
        },
        reset() {
            resetPreferences();
            ElMessage.success('已恢复默认设置');
        },
    },
};
</script>

<style scoped>
.settings-card {
    max-width: 760px;
}
.card-title {
    font-weight: 600;
}
.notice {
    margin-bottom: 20px;
}
.section + .section {
    margin-top: 24px;
    padding-top: 20px;
    border-top: 1px solid var(--app-border);
}
.section-title {
    margin: 0 0 14px;
    font-size: 14px;
    font-weight: 600;
    color: #303133;
}
.setting-row {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 16px;
    padding: 10px 0;
}
.row-title {
    font-size: 13px;
    color: #303133;
}
.row-sub {
    margin-top: 4px;
    font-size: 12px;
    color: #909399;
}
.size-select {
    width: 110px;
}
.section-actions {
    margin-top: 12px;
}
.session-desc {
    max-width: 560px;
    font-size: 13px;
}
</style>
