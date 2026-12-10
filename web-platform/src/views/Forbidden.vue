<template>
    <el-result icon="warning" title="403" sub-title="没有访问权限">
        <template #extra>
            <el-button type="primary" @click="$router.push({ name: 'home' })">返回首页</el-button>
        </template>
    </el-result>
</template>
