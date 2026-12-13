<template>
    <div class="onboarding-page">
        <el-card class="onboarding-card" shadow="always">
            <template #header>
                <div class="card-title">激活账号并加入租户</div>
            </template>

            <el-alert
                v-if="!token"
                type="error"
                :closable="false"
                show-icon
                title="邀请链接无效或缺少令牌。"
            />

            <template v-else-if="!success">
                <p class="hint">
                    请设置登录密码并确认显示名称。账号激活后将自动加入邀请租户。
                </p>
                <el-form :model="form" label-width="90px" @submit.prevent="submit">
                    <el-form-item label="显示名称" required>
                        <el-input v-model="form.display_name" maxlength="100" />
                    </el-form-item>
                    <el-form-item label="登录密码" required>
                        <el-input
                            v-model="form.password"
                            type="password"
                            show-password
                            autocomplete="new-password"
                            placeholder="至少 8 个字符"
                        />
                    </el-form-item>
                    <el-form-item label="确认密码" required>
                        <el-input
                            v-model="form.confirm"
                            type="password"
                            show-password
                            autocomplete="new-password"
                        />
                    </el-form-item>
                    <el-form-item>
                        <el-button type="primary" :loading="loading" @click="submit">
                            激活并加入租户
                        </el-button>
                    </el-form-item>
                </el-form>
            </template>

            <template v-else>
                <el-result icon="success" title="账号已激活">
                    <template #sub-title>
                        <p>账号：{{ username }}</p>
                        <p>已加入租户：{{ tenantName || '-' }}</p>
                    </template>
                    <template #extra>
                        <el-button type="primary" @click="goHome">进入工作台</el-button>
                        <el-button @click="goLogin">去登录</el-button>
                    </template>
                </el-result>
            </template>
        </el-card>
    </div>
</template>

<script>
import { ElMessage } from 'element-plus';
import { completeOnboarding } from '@/api/auth';
import { useAuthStore } from '@/stores/auth.js';

export default {
    name: 'OnboardingView',
    data() {
        return {
            auth: useAuthStore(),
            token: null,
            loading: false,
            success: false,
            username: '',
            tenantName: '',
            form: {
                display_name: '',
                password: '',
                confirm: '',
            },
        };
    },
    mounted() {
        this.token = this.$route.query.token ?? null;
        if (this.token) {
            this.form.display_name = this.$route.query.name ?? '';
        }
    },
    methods: {
        async submit() {
            if (this.loading) return;
            if (!this.form.display_name.trim()) {
                ElMessage.warning('请输入显示名称');
                return;
            }
            if (this.form.password.length < 8) {
                ElMessage.warning('密码至少 8 个字符');
                return;
            }
            if (this.form.password !== this.form.confirm) {
                ElMessage.warning('两次输入的密码不一致');
                return;
            }
            this.loading = true;
            try {
                const response = await completeOnboarding({
                    token: this.token,
                    password: this.form.password,
                    display_name: this.form.display_name.trim(),
                });
                const data = response.data.data;
                this.username = data.username;
                this.tenantName = data.tenant_name;
                this.success = true;
                try {
                    await this.auth.login(this.username, this.form.password);
                    ElMessage.success('账号已激活并登录');
                } catch {
                    ElMessage.success('账号已激活，请使用新密码登录');
                }
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '账号激活失败');
            } finally {
                this.loading = false;
            }
        },
        goHome() {
            if (this.auth.isAuthenticated) {
                this.$router.push({ name: 'home' });
            } else {
                this.goLogin();
            }
        },
        goLogin() {
            this.$router.push({ name: 'login', query: { username: this.username } });
        },
    },
};
</script>

<style scoped>
.onboarding-page {
    min-height: 100vh;
    display: flex;
    align-items: center;
    justify-content: center;
    padding: 24px;
    background: var(--app-bg, #f4f6fa);
}
.onboarding-card {
    width: 100%;
    max-width: 520px;
}
.card-title {
    font-weight: 600;
}
.hint {
    margin: 0 0 18px;
    font-size: 13px;
    color: #909399;
}
</style>
