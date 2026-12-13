import ElementPlus from 'element-plus';
import { ElMessage } from 'element-plus';
import zhCn from 'element-plus/es/locale/lang/zh-cn';
import 'element-plus/dist/index.css';
import 'element-plus/theme-chalk/dark/css-vars.css';
import { createPinia } from 'pinia';
import { createApp, watch } from 'vue';
import App from './App.vue';
import router from './router';
import { permission } from './directives/permission.js';
import { useAuthStore } from './stores/auth.js';
import { attachAuth, refreshSession } from './utils/http.js';
import { preferences } from './utils/preferences.js';
import './styles/tokens.css';
import './styles/reset.css';
import './styles/dark.css';

const SESSION_EXPIRED = '登录已过期，请重新登录';

const app = createApp(App);
const pinia = createPinia();

app.use(pinia);

// 必须先绑定 token 读取与过期回调，再安装路由：首次导航守卫会立即恢复会话并请求用户信息。
const auth = useAuthStore(pinia);
attachAuth(
    () => auth.accessToken,
    (data) => auth.applyTokens(data),
    () => {
        ElMessage.warning(SESSION_EXPIRED);
        auth.clear();
        router.push({ name: 'login' });
    },
);

// Access Token 仅在内存保存，过期前主动续期。
let refreshTimer = null;
watch(
    () => auth.expiresAt,
    (expiresAt) => {
        if (refreshTimer) {
            clearTimeout(refreshTimer);
            refreshTimer = null;
        }
        if (!expiresAt) return;
        const delay = Date.parse(expiresAt) - Date.now() - 60_000;
        refreshTimer = setTimeout(() => {
            void refreshSession().catch(() => {});
        }, Math.max(delay, 0));
    },
    { immediate: true },
);

app.use(router);
app.use(ElementPlus, { locale: zhCn });
app.directive('permission', permission);

watch(
    () => preferences.theme,
    (theme) => {
        document.documentElement.classList.toggle('dark', theme === 'dark');
    },
    { immediate: true },
);

app.mount('#app');
