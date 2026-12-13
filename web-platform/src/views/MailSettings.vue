<template>
    <div class="mail-page">
        <div class="page-head">
            <div>
                <h2>邮件设置</h2>
                <p>SMTP 配置保存在数据库中；授权码只保存加密密文，页面不会回显。</p>
            </div>
            <el-button @click="load">刷新</el-button>
        </div>

        <el-card shadow="never" v-loading="loading">
            <el-alert
                type="info"
                :closable="false"
                show-icon
                class="notice"
                title="QQ 邮箱需要先在邮箱设置中开启 SMTP 服务，并使用授权码作为密码，不是 QQ 登录密码。"
            />

            <el-form :model="form" label-width="130px" class="mail-form">
                <el-form-item label="启用邮件发送">
                    <el-switch v-model="form.enabled" />
                    <span class="form-hint">关闭后邀请仍会创建，但不会发送邮件。</span>
                </el-form-item>
                <el-form-item label="SMTP 主机" required>
                    <el-input v-model="form.smtp_host" placeholder="smtp.qq.com" />
                </el-form-item>
                <el-form-item label="SMTP 端口" required>
                    <el-input-number v-model="form.smtp_port" :min="1" :max="65535" />
                    <span class="form-hint">QQ 邮箱常用 465（SSL）或 587（STARTTLS）。</span>
                </el-form-item>
                <el-form-item label="SSL">
                    <el-switch v-model="form.smtp_secure" />
                    <span class="form-hint">465 端口建议开启；587 端口通常关闭。</span>
                </el-form-item>
                <el-form-item label="SMTP 账号" required>
                    <el-input v-model="form.smtp_user" placeholder="867007845@qq.com" />
                </el-form-item>
                <el-form-item label="SMTP 授权码">
                    <el-input
                        v-model="form.smtp_secret"
                        type="password"
                        show-password
                        autocomplete="new-password"
                        :placeholder="settings?.has_secret ? '已配置，留空表示不修改' : '请输入邮箱 SMTP 授权码'"
                    />
                    <div class="form-hint">
                        仅写入数据库加密保存；读取接口不会返回授权码。
                        <span v-if="settings?.has_secret" class="secret-tag">已配置</span>
                    </div>
                    <el-checkbox v-if="settings?.has_secret" v-model="form.clear_secret">
                        清除已保存授权码
                    </el-checkbox>
                </el-form-item>
                <el-form-item label="发件人名称" required>
                    <el-input v-model="form.from_name" placeholder="mtap 平台" />
                </el-form-item>
                <el-form-item label="发件人地址" required>
                    <el-input v-model="form.from_address" placeholder="867007845@qq.com" />
                </el-form-item>
                <el-form-item label="回复地址">
                    <el-input v-model="form.reply_to" placeholder="可选，例如 support@example.com" />
                </el-form-item>
                <el-form-item label="租户端地址" required>
                    <el-input v-model="form.tenant_app_url" placeholder="http://127.0.0.1:5174" />
                    <div class="form-hint">邀请邮件中的链接使用该地址；生产环境必须是 HTTPS 正式域名。</div>
                </el-form-item>
                <el-form-item>
                    <el-button type="primary" :loading="saving" @click="save">保存配置</el-button>
                </el-form-item>
            </el-form>

            <el-divider />

            <div class="test-row">
                <div>
                    <div class="row-title">发送测试邮件</div>
                    <div class="form-hint">使用已保存的配置发送；请先保存再测试。</div>
                </div>
                <div class="test-actions">
                    <el-input v-model="testRecipient" placeholder="接收测试邮件的地址" class="test-input" />
                    <el-button :loading="testing" @click="sendTest">发送测试</el-button>
                </div>
            </div>

            <el-descriptions v-if="settings?.last_test_at" :column="2" border class="test-result">
                <el-descriptions-item label="最近测试时间">
                    {{ formatDateTime(settings.last_test_at) }}
                </el-descriptions-item>
                <el-descriptions-item label="测试结果">
                    <el-tag :type="settings.last_test_status === 'success' ? 'success' : 'danger'" size="small">
                        {{ settings.last_test_status === 'success' ? '成功' : '失败' }}
                    </el-tag>
                    <span v-if="settings.last_test_error" class="error-code">
                        {{ settings.last_test_error }}
                    </span>
                </el-descriptions-item>
            </el-descriptions>
        </el-card>
    </div>
</template>

<script>
import { ElMessage } from 'element-plus';
import {
    getMailSettings,
    sendTestMail,
    updateMailSettings,
} from '@/api/mail';
import { formatDateTime } from '@/utils/format.js';

export default {
    name: 'MailSettingsView',
    data() {
        return {
            settings: null,
            loading: false,
            saving: false,
            testing: false,
            testRecipient: '',
            form: {
                enabled: false,
                smtp_host: 'smtp.qq.com',
                smtp_port: 465,
                smtp_secure: true,
                smtp_user: '',
                smtp_secret: '',
                clear_secret: false,
                from_name: 'mtap 平台',
                from_address: '',
                reply_to: '',
                tenant_app_url: 'http://127.0.0.1:5174',
                version: 1,
            },
        };
    },
    mounted() {
        this.load();
    },
    methods: {
        formatDateTime,
        async load() {
            this.loading = true;
            try {
                const response = await getMailSettings();
                const data = response.data.data;
                this.settings = data;
                this.form = {
                    enabled: data.enabled,
                    smtp_host: data.smtp_host,
                    smtp_port: data.smtp_port,
                    smtp_secure: data.smtp_secure,
                    smtp_user: data.smtp_user ?? '',
                    smtp_secret: '',
                    clear_secret: false,
                    from_name: data.from_name,
                    from_address: data.from_address ?? '',
                    reply_to: data.reply_to ?? '',
                    tenant_app_url: data.tenant_app_url,
                    version: data.version,
                };
                if (!this.testRecipient) {
                    this.testRecipient = data.smtp_user ?? '';
                }
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '邮件配置加载失败');
            } finally {
                this.loading = false;
            }
        },
        async save() {
            if (this.saving) return;
            this.saving = true;
            try {
                const payload = {
                    enabled: this.form.enabled,
                    smtp_host: this.form.smtp_host,
                    smtp_port: this.form.smtp_port,
                    smtp_secure: this.form.smtp_secure,
                    smtp_user: this.form.smtp_user,
                    from_name: this.form.from_name,
                    from_address: this.form.from_address,
                    reply_to: this.form.reply_to || null,
                    tenant_app_url: this.form.tenant_app_url,
                    version: this.form.version,
                    clear_secret: this.form.clear_secret,
                };
                if (this.form.smtp_secret) {
                    payload.smtp_secret = this.form.smtp_secret;
                }
                const response = await updateMailSettings(payload);
                if (!response.data.data.ok) {
                    ElMessage.error(response.data.data.error ?? '保存失败');
                    return;
                }
                ElMessage.success('邮件配置已保存');
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '保存失败');
            } finally {
                this.saving = false;
            }
        },
        async sendTest() {
            if (!this.testRecipient.trim()) {
                ElMessage.warning('请输入测试收件地址');
                return;
            }
            this.testing = true;
            try {
                const response = await sendTestMail({ recipient: this.testRecipient.trim() });
                const result = response.data.data;
                if (result.sent) {
                    ElMessage.success('测试邮件已发送');
                } else {
                    ElMessage.error(`发送失败：${result.reason ?? 'MAIL_SEND_FAILED'}`);
                }
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '测试发送失败');
            } finally {
                this.testing = false;
            }
        },
    },
};
</script>

<style scoped>
.mail-page {
    display: flex;
    flex-direction: column;
    gap: 16px;
}
.page-head {
    display: flex;
    align-items: flex-start;
    justify-content: space-between;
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
.notice {
    margin-bottom: 18px;
}
.mail-form {
    max-width: 760px;
}
.form-hint {
    margin-left: 8px;
    font-size: 12px;
    color: #909399;
}
.secret-tag {
    margin-left: 8px;
    color: #67c23a;
}
.test-row {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 16px;
}
.row-title {
    font-size: 14px;
    font-weight: 600;
    color: #303133;
}
.test-actions {
    display: flex;
    gap: 8px;
    align-items: center;
}
.test-input {
    width: 280px;
}
.test-result {
    max-width: 700px;
    margin-top: 16px;
}
.error-code {
    margin-left: 8px;
    font-size: 12px;
    color: #f56c6c;
}
</style>
