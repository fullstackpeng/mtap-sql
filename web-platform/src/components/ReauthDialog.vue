<template>
    <el-dialog
        v-model="visible"
        title="重新认证"
        width="420px"
        :close-on-click-modal="false"
        @closed="reset"
    >
        <el-alert
            type="warning"
            :closable="false"
            show-icon
            title="高风险操作需要最近 5 分钟内的完整认证。"
            class="hint"
        />

        <template v-if="!ticket">
            <el-form label-width="0" @submit.prevent="submitPassword">
                <el-form-item>
                    <el-input
                        v-model="password"
                        type="password"
                        placeholder="请输入当前账号密码"
                        autocomplete="current-password"
                        show-password
                        @keyup.enter="submitPassword"
                    />
                </el-form-item>
            </el-form>
            <div class="actions">
                <el-button type="primary" :loading="loading" @click="submitPassword">
                    验证密码
                </el-button>
            </div>
        </template>

        <template v-else>
            <p class="mfa-text">该账号已启用 WebAuthn，请继续完成安全密钥验证。</p>
            <div class="actions">
                <el-button type="primary" :loading="loading" @click="submitMfa">
                    验证安全密钥
                </el-button>
            </div>
        </template>
    </el-dialog>
</template>

<script>
import { ElMessage } from 'element-plus';
import { startAuthentication } from '@simplewebauthn/browser';
import { reauth, reauthVerify } from '@/api/auth';

export default {
    name: 'ReauthDialog',
    data() {
        return {
            visible: false,
            password: '',
            ticket: null,
            options: null,
            loading: false,
        };
    },
    methods: {
        open() {
            this.reset();
            this.visible = true;
        },
        reset() {
            this.password = '';
            this.ticket = null;
            this.options = null;
            this.loading = false;
        },
        finish() {
            ElMessage.success('认证已刷新，请重试刚才的操作');
            this.visible = false;
            this.$emit('done');
        },
        async submitPassword() {
            if (this.loading || !this.password) return;
            this.loading = true;
            try {
                const response = await reauth({ password: this.password });
                const data = response.data.data;
                if (data.mfa_required) {
                    this.ticket = data.mfa_ticket;
                    this.options = data.options;
                    this.loading = false;
                    await this.submitMfa();
                    return;
                }
                this.finish();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '重新认证失败');
            } finally {
                this.loading = false;
            }
        },
        async submitMfa() {
            if (this.loading) return;
            this.loading = true;
            try {
                const assertion = await startAuthentication({ optionsJSON: this.options });
                await reauthVerify({
                    mfa_ticket: this.ticket,
                    response: assertion,
                });
                this.finish();
            } catch (error) {
                const code = error.response?.data?.code;
                ElMessage.error(code ?? '安全密钥验证已取消或不受支持');
            } finally {
                this.loading = false;
            }
        },
    },
};
</script>

<style scoped>
.hint {
    margin-bottom: 16px;
}
.mfa-text {
    margin: 0 0 12px;
    font-size: 13px;
    color: var(--app-text-secondary, #606266);
}
.actions {
    display: flex;
    justify-content: flex-end;
}
</style>
