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
        // 只有会话真正失效时才提示；网络抖动导致的失败也按失效处理，避免停留在已失效页面。
        ElMessage.warning(SESSION_EXPIRED);
        auth.clear();
        router.push({ name: 'login' });
    },
);

// Access Token 仅在内存保存，过期前主动续期；续期失败由 attachAuth 的过期回调统一提示并回到登录页。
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

// 主题偏好应用到根节点，Element Plus 暗色变量与自定义 dark.css 均以 html.dark 为开关。
watch(
    () => preferences.theme,
    (theme) => {
        document.documentElement.classList.toggle('dark', theme === 'dark');
    },
    { immediate: true },
);

app.mount('#app');
