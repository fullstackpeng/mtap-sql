import ElementPlus from 'element-plus';
import 'element-plus/dist/index.css';
import { createPinia } from 'pinia';
import { createApp } from 'vue';
import App from './App.vue';
import router from './router';
import { permission } from './directives/permission.js';
import { useAuthStore } from './stores/auth.js';
import { attachAuth } from './utils/http.js';
import './styles/tokens.css';
import './styles/reset.css';

const app = createApp(App);
const pinia = createPinia();

app.use(pinia);
app.use(router);
app.use(ElementPlus);
app.directive('permission', permission);

const auth = useAuthStore(pinia);
attachAuth(
    () => auth.accessToken,
    (data) => auth.applyTokens(data),
    () => auth.clear(),
);

app.mount('#app');
