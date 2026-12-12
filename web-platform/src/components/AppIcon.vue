<template>
    <svg
        class="app-icon"
        viewBox="0 0 24 24"
        fill="none"
        stroke="currentColor"
        stroke-width="1.6"
        stroke-linecap="round"
        stroke-linejoin="round"
        aria-hidden="true"
    >
        <path :d="path" />
    </svg>
</template>

<script>
const paths = {
    overview: 'M4 4h7v7H4zM13 4h7v7h-7zM4 13h7v7H4zM13 13h7v7h-7z',
    dashboard: 'M4 4h16v16H4zM4 10h16M10 4v16',
    setting:
        'M12 8a4 4 0 1 0 0 8 4 4 0 0 0 0-8zm9 4-2-1 1-2-2-2-2 1-1-2h-2l-1 2-2-1-2 2 1 2-2 1v2l2 1-1 2 2 2 2-1 1 2h2l1-2 2 1 2-2-1-2 2-1z',
    db: 'M4 5c0-1.7 3.6-3 8-3s8 1.3 8 3-3.6 3-8 3-8-1.3-8-3zm0 0v6c0 1.7 3.6 3 8 3s8-1.3 8-3V5M4 11v6c0 1.7 3.6 3 8 3s8-1.3 8-3v-6',
    rfid: 'M4 8a10 10 0 0 1 16 0M7 11a6 6 0 0 1 10 0M10 14a2 2 0 0 1 4 0M12 18h.01',
    wms: 'M3 7l9-4 9 4v10l-9 4-9-4zM3 7l9 4 9-4M12 11v10',
    search: 'M10 4a6 6 0 1 0 0 12 6 6 0 0 0 0-12zm5 11 5 5',
    bell: 'M12 3a6 6 0 0 0-6 6v5l-2 3h16l-2-3V9a6 6 0 0 0-6-6zm-2 17h4',
    moon: 'M20 14a8 8 0 0 1-10-10 8 8 0 1 0 10 10z',
    sun: 'M12 4V2m0 20v-2M4 12H2m20 0h-2M5.6 5.6 4.2 4.2m14.2 14.2-1.4-1.4M5.6 18.4l-1.4 1.4M18.4 5.6l1.4-1.4M12 7a5 5 0 1 0 0 10 5 5 0 0 0 0-10z',
    fullscreen: 'M4 9V4h5M20 9V4h-5M4 15v5h5M20 15v5h-5',
    fullscreenExit: 'M9 4v5H4M15 4v5h5M9 20v-5H4M15 20v-5h5',
    user: 'M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8zm-7 8a7 7 0 0 1 14 0',
    menu: 'M4 6h16M4 12h16M4 18h16',
    menuFold: 'M15 5l-7 7 7 7',
    menuUnfold: 'M9 5l7 7-7 7',
};

export default {
    name: 'AppIcon',
    props: {
        name: {
            type: String,
            required: true,
        },
    },
    computed: {
        path() {
            return paths[this.name] ?? paths.overview;
        },
    },
};
</script>

<style scoped>
.app-icon {
    width: 18px;
    height: 18px;
    display: block;
}
</style>
