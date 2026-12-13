<template>
    <div class="login-page">
        <aside class="brand-panel">
            <div class="brand-head">
                <svg class="logo" viewBox="0 0 40 40" aria-hidden="true">
                    <defs>
                        <linearGradient id="logoGradient" x1="0" y1="0" x2="1" y2="1">
                            <stop offset="0%" stop-color="#4facfe" />
                            <stop offset="100%" stop-color="#7b5cff" />
                        </linearGradient>
                    </defs>
                    <path d="M6 24a8 8 0 0 1 12-7 8 8 0 0 1 14 3 7 7 0 0 1-3 13H10A7 7 0 0 1 6 24z" fill="url(#logoGradient)" />
                    <circle cx="15" cy="18" r="3" fill="#ffffff" opacity=".85" />
                </svg>
                <span>租户管理系统</span>
            </div>

            <div class="brand-main">
                <svg class="hero-art" viewBox="0 0 520 340" aria-hidden="true">
                    <defs>
                        <linearGradient id="heroBase" x1="0" y1="0" x2="1" y2="1">
                            <stop offset="0%" stop-color="#5b8cff" />
                            <stop offset="100%" stop-color="#2a4fd6" />
                        </linearGradient>
                        <linearGradient id="heroScreen" x1="0" y1="0" x2="1" y2="1">
                            <stop offset="0%" stop-color="#89f7fe" />
                            <stop offset="100%" stop-color="#4f7cff" />
                        </linearGradient>
                        <linearGradient id="heroPink" x1="0" y1="0" x2="1" y2="1">
                            <stop offset="0%" stop-color="#a86bff" />
                            <stop offset="100%" stop-color="#6a4bff" />
                        </linearGradient>
                    </defs>
                    <ellipse cx="260" cy="276" rx="158" ry="30" fill="#b9cdf5" opacity=".45" />
                    <polygon points="260,250 405,190 260,130 115,190" fill="url(#heroBase)" />
                    <polygon points="260,238 383,190 260,142 137,190" fill="#79a5ff" opacity=".55" />
                    <polygon points="260,250 405,190 405,204 260,264 115,204 115,190" fill="#1f3fae" opacity=".8" />
                    <path d="M160 182l34-16v-38l-34 16z" fill="url(#heroPink)" />
                    <path d="M160 182l34-16 34 16-34 16z" fill="#7f5cff" />
                    <path d="M194 166l34-16v38l-34 16z" fill="#5b41d8" />
                    <rect x="236" y="130" width="56" height="40" rx="5" fill="#e8f1ff" transform="skewY(-9)" />
                    <rect x="244" y="136" width="40" height="28" rx="3" fill="url(#heroScreen)" transform="skewY(-9)" />
                    <rect x="316" y="86" width="78" height="54" rx="6" fill="#eef4ff" transform="skewY(-8)" />
                    <rect x="324" y="94" width="62" height="38" rx="4" fill="url(#heroScreen)" transform="skewY(-8)" />
                    <path d="M330 120l14-14 10 10 14-19" fill="none" stroke="#ffffff" stroke-width="3" stroke-linecap="round" stroke-linejoin="round" />
                    <circle cx="212" cy="232" r="12" fill="#6f8dff" />
                    <circle cx="238" cy="244" r="7" fill="#a86bff" />
                    <ellipse cx="310" cy="218" rx="20" ry="9" fill="#5ce1e6" opacity=".8" />
                    <path d="M370 160a34 34 0 0 1 34 34" fill="none" stroke="#8ef0ff" stroke-width="3" stroke-dasharray="6 6" />
                </svg>
                <h1>集中管理本租户的成员、权益与用量</h1>
                <p>组织管理 · 订阅权益 · 租户 RBAC · 操作审计</p>
            </div>

            <div class="brand-foot">© 2026 租户管理系统</div>
        </aside>

        <main class="form-panel">
            <div class="form-toolbar">
                <button
                    class="theme-toggle"
                    type="button"
                    :title="theme === 'dark' ? '切换为浅色主题' : '切换为深色主题'"
                    @click="toggleTheme"
                >
                    <AppIcon :name="theme === 'dark' ? 'sun' : 'moon'" />
                </button>
            </div>

            <div v-if="!mfaTicket" class="login-box">
                <h2>欢迎回来 <span class="wave">👋</span></h2>
                <p class="subtitle">请输入租户成员账号以管理当前租户的工作台</p>

                <el-alert
                    v-if="inviteToken"
                    class="invite-hint"
                    type="info"
                    :closable="false"
                    show-icon
                    title="检测到成员邀请，登录后将自动加入租户。"
                />

                <el-form :model="form" label-width="0" @submit.prevent="submit">
                    <el-form-item class="field">
                        <el-input v-model="form.username" placeholder="admin" autocomplete="username" />
                    </el-form-item>
                    <el-form-item class="field">
                        <el-input
                            v-model="form.password"
                            type="password"
                            placeholder="请输入密码"
                            autocomplete="current-password"
                            show-password
                        />
                    </el-form-item>

                    <el-button type="primary" class="submit" :loading="loading" @click="submit">
                        登录
                    </el-button>
                </el-form>
            </div>

            <div v-else class="login-box">
                <h2>安全验证</h2>
                <p class="subtitle">
                    该账号已启用 WebAuthn 多因素认证，请使用已注册的安全密钥完成验证。
                </p>
                <el-button
                    type="primary"
                    class="submit"
                    :loading="mfaLoading"
                    @click="verifyMfa"
                >
                    验证安全密钥
                </el-button>
                <div class="mfa-back">
                    <el-button link @click="resetMfa">返回重新登录</el-button>
                </div>
            </div>

            <div class="form-footer">
                <span>ICP备 00000000号</span>
                <span>Copyright © 2026 租户管理系统</span>
            </div>
        </main>
    </div>
</template>

<script>
import { ElMessage } from 'element-plus';
import { startAuthentication } from '@simplewebauthn/browser';
import { acceptInvitation } from '@/api/auth';
import AppIcon from '@/components/AppIcon.vue';
import { useAuthStore } from '@/stores/auth.js';
import { preferences, savePreferences } from '@/utils/preferences.js';
import { hasSessionFlag } from '@/utils/session-flag.js';

export default {
    name: 'LoginView',
    components: { AppIcon },
    data() {
        return {
            auth: useAuthStore(),
            // 本地开发默认账号，生产部署前必须移除或改为环境配置。
            form: { username: 'devadmin', password: 'DevOnly@123456' },
            loading: false,
            mfaTicket: null,
            mfaOptions: null,
            mfaLoading: false,
            inviteToken: null,
        };
    },
    computed: {
        theme() {
            return preferences.theme;
        },
    },
    async mounted() {
        if (this.$route.query.username) {
            this.form.username = String(this.$route.query.username);
        }
        this.inviteToken = this.$route.query.invite ?? null;
        if (!this.inviteToken) return;
        if (!this.auth.accessToken) {
            if (!hasSessionFlag()) return;
            const restored = await this.auth.silentRefresh();
            if (!restored) return;
            await this.auth.fetchMe();
        }
        await this.completeLogin();
    },
    methods: {
        async completeLogin() {
            if (this.inviteToken) {
                try {
                    const response = await acceptInvitation({ token: this.inviteToken });
                    const data = response.data.data;
                    await this.auth.fetchMe();
                    if (data.tenant_id) {
                        await this.auth.selectTenant(String(data.tenant_id));
                    }
                    ElMessage.success(`已加入租户「${data.tenant_name ?? data.tenant_code}」`);
                } catch (error) {
                    ElMessage.error(error.response?.data?.code ?? '邀请接受失败');
                }
            }
            this.$router.push({ name: 'home' });
        },
        toggleTheme() {
            preferences.theme = preferences.theme === 'dark' ? 'light' : 'dark';
            savePreferences();
        },
        async submit() {
            if (this.loading) return;
            this.loading = true;
            try {
                const result = await this.auth.login(this.form.username, this.form.password);
                if (result?.mfa_required) {
                    this.mfaTicket = result.mfa_ticket;
                    this.mfaOptions = result.options;
                    await this.verifyMfa();
                    return;
                }
                await this.completeLogin();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '登录失败');
            } finally {
                this.loading = false;
            }
        },
        async verifyMfa() {
            if (this.mfaLoading) return;
            this.mfaLoading = true;
            try {
                const assertion = await startAuthentication({
                    optionsJSON: this.mfaOptions,
                });
                await this.auth.verifyMfa(this.mfaTicket, assertion);
                await this.completeLogin();
            } catch (error) {
                const code = error.response?.data?.code;
                if (code) {
                    ElMessage.error(code);
                } else {
                    ElMessage.warning('安全密钥验证已取消或不受支持');
                }
            } finally {
                this.mfaLoading = false;
            }
        },
        resetMfa() {
            this.mfaTicket = null;
            this.mfaOptions = null;
        },
    },
};
</script>

<style scoped>
.login-page {
    min-height: 100vh;
    display: grid;
    grid-template-columns: 46% 54%;
    background: #ffffff;
}

.brand-panel {
    position: relative;
    padding: 28px 44px;
    display: flex;
    flex-direction: column;
    justify-content: space-between;
    background: linear-gradient(145deg, #eef2f8 0%, #dbe7fb 52%, #c9dcf8 100%);
    overflow: hidden;
}
.brand-panel::after {
    content: '';
    position: absolute;
    width: 420px;
    height: 420px;
    right: -160px;
    top: 80px;
    border-radius: 50%;
    background: radial-gradient(circle, rgba(91, 140, 255, 0.22), transparent 70%);
}
.brand-head {
    position: relative;
    z-index: 1;
    display: flex;
    align-items: center;
    gap: 10px;
    font-size: 18px;
    font-weight: 600;
    color: #303133;
}
.logo {
    width: 32px;
    height: 32px;
}
.brand-main {
    position: relative;
    z-index: 1;
    text-align: center;
}
.hero-art {
    width: min(90%, 520px);
    height: auto;
}
.brand-main h1 {
    margin: 8px 0 6px;
    font-size: 24px;
    color: #2b3a55;
}
.brand-main p {
    margin: 0;
    font-size: 13px;
    color: #6b7a95;
    letter-spacing: 1px;
}
.brand-foot {
    position: relative;
    z-index: 1;
    font-size: 12px;
    color: #8a97ad;
}

.form-panel {
    position: relative;
    display: flex;
    align-items: center;
    justify-content: center;
    padding: 80px 24px 64px;
}
.form-toolbar {
    position: absolute;
    top: 22px;
    right: 28px;
    display: flex;
    align-items: center;
    gap: 14px;
    color: #909399;
}
.form-toolbar .app-icon {
    width: 16px;
    height: 16px;
}
.theme-toggle {
    display: inline-flex;
    align-items: center;
    justify-content: center;
    padding: 4px;
    border: none;
    background: transparent;
    color: inherit;
    cursor: pointer;
    border-radius: 4px;
}
.theme-toggle:hover {
    color: var(--app-primary);
    background: rgba(64, 158, 255, 0.1);
}
.toolbar-divider {
    width: 1px;
    height: 14px;
    background: #dcdfe6;
}
.login-box {
    width: 100%;
    max-width: 360px;
}
.mfa-back {
    margin-top: 12px;
    text-align: center;
}
.invite-hint {
    margin-bottom: 18px;
}
.login-box h2 {
    margin: 0 0 8px;
    font-size: 30px;
    color: #1f2d3d;
}
.wave {
    font-size: 24px;
}
.subtitle {
    margin: 0 0 28px;
    font-size: 13px;
    color: #909399;
}
.field {
    margin-bottom: 18px;
}
.submit {
    width: 100%;
    height: 42px;
    font-weight: 600;
}
.form-footer {
    position: absolute;
    bottom: 20px;
    left: 0;
    right: 0;
    display: flex;
    justify-content: center;
    gap: 16px;
    font-size: 11px;
    color: #c0c4cc;
}

@media (max-width: 900px) {
    .login-page {
        grid-template-columns: 1fr;
    }
    .brand-panel {
        display: none;
    }
}
</style>
