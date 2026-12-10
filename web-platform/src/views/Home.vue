<template>
    <div>
        <el-card>
            <template #header>
                <span>平台运营概览</span>
            </template>
            <p>当前账号：{{ auth.user?.display_name ?? '-' }}</p>
            <p>有效权限（由服务端返回，仅用于展示）：</p>
            <el-tag v-for="code in auth.permissions" :key="code" class="permission-tag">
                {{ code }}
            </el-tag>
        </el-card>
    </div>
</template>

<script>
import { useAuthStore } from '@/stores/auth.js';

export default {
    name: 'PlatformHome',
    data() {
        return { auth: useAuthStore() };
    },
};
</script>

<style scoped>
.permission-tag {
    margin: 0 8px 8px 0;
}
</style>
