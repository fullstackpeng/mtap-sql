const viewMap = {
    'platform.overview': () => import('@/views/Home.vue'),
};

export function resolveView(key) {
    return Object.hasOwn(viewMap, key) ? viewMap[key] : null;
}

export const viewKeys = Object.keys(viewMap);
