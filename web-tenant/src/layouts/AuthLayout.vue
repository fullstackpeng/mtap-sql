<template>
    <div class="auth-shell">
        <router-view />
    </div>
</template>

<style scoped>
.auth-shell {
    min-height: 100vh;
    display: flex;
    align-items: center;
    justify-content: center;
    background: var(--app-bg);
}
</style>
