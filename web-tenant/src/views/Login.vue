<template>
    <el-card class="login-card">
        <h2 class="login-title">租户端登录</h2>
        <el-form :model="form" label-width="72px" @submit.prevent="submit">
            <el-form-item label="账号">
                <el-input v-model="form.username" autocomplete="username" />
            </el-form-item>
            <el-form-item label="密码">
                <el-input
                    v-model="form.password"
                    type="password"
                    autocomplete="current-password"
                    show-password
                />
            </el-form-item>
            <el-button type="primary" :loading="loading" class="login-button" @click="submit">
                登录
            </el-button>
        </el-form>
    </el-card>
</template>

<script>
import { ElMessage } from 'element-plus';
import { useAuthStore } from '@/stores/auth.js';

export default {
    name: 'LoginView',
    data() {
        return {
            auth: useAuthStore(),
            form: { username: '', password: '' },
            loading: false,
        };
    },
    methods: {
        async submit() {
            if (this.loading) return;
            this.loading = true;
            try {
                await this.auth.login(this.form.username, this.form.password);
                this.$router.push({ name: 'home' });
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '登录失败');
            } finally {
                this.loading = false;
            }
        },
    },
};
</script>

<style scoped>
.login-card {
    width: 400px;
}
.login-title {
    margin: 0 0 24px;
    text-align: center;
    font-size: 20px;
}
.login-button {
    width: 100%;
}
</style>
