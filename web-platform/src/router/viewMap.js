const viewMap = {
    'platform.overview': () => import('@/views/Home.vue'),
    'platform.tenants': () => import('@/views/TenantList.vue'),
};

export function resolveView(key) {
    return Object.hasOwn(viewMap, key) ? viewMap[key] : null;
}

export const viewKeys = Object.keys(viewMap);

export const viewMeta = {
    'platform.overview': '运营概览',
    'platform.tenants': '租户列表',
};
