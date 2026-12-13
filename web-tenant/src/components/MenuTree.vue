<template>
    <el-sub-menu v-if="node.menu_type === 'group'" :index="String(node.id)">
        <template #title>
            <AppIcon v-if="node.icon" :name="node.icon" />
            <span>{{ node.name }}</span>
        </template>
        <MenuTree v-for="child in node.children" :key="child.id" :node="child" />
    </el-sub-menu>
    <el-menu-item v-else :index="node.route_path">
        <AppIcon v-if="node.icon" :name="node.icon" />
        <template #title>{{ node.name }}</template>
    </el-menu-item>
</template>

<script>
import AppIcon from '@/components/AppIcon.vue';

export default {
    name: 'TenantMenuTree',
    components: { AppIcon },
    props: {
        node: { type: Object, required: true },
    },
};
</script>
