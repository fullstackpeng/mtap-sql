<template>
    <el-drawer v-model="visible" title="通知" size="420px">
        <template #header>
            <div class="drawer-head">
                <span class="drawer-title">通知</span>
                <el-button v-if="unread > 0" link type="primary" @click="readAll">全部已读</el-button>
            </div>
        </template>

        <div v-loading="loading" class="notification-list">
            <div v-if="!items.length" class="empty">暂无通知</div>
            <div
                v-for="item in items"
                :key="item.id"
                class="notification-item"
                :class="{ unread: !item.read_at }"
            >
                <div class="notification-main">
                    <div class="notification-title">
                        <span v-if="!item.read_at" class="dot"></span>
                        {{ item.title }}
                    </div>
                    <div class="notification-body">{{ item.body }}</div>
                    <div class="notification-meta">
                        <span>{{ formatDateTime(item.created_at) }}</span>
                        <span v-if="item.category">{{ item.category }}</span>
                    </div>
                </div>
                <div class="notification-actions">
                    <el-button
                        v-if="!item.read_at"
                        link
                        type="primary"
                        @click="markRead(item)"
                    >
                        标为已读
                    </el-button>
                    <el-button
                        v-if="item.action_type"
                        link
                        type="primary"
                        @click="openAction(item)"
                    >
                        查看
                    </el-button>
                    <el-button link type="info" @click="archive(item)">归档</el-button>
                </div>
            </div>
        </div>

        <div v-if="items.length < total" class="load-more">
            <el-button link type="primary" :loading="loading" @click="loadMore">
                加载更多
            </el-button>
        </div>
    </el-drawer>
</template>

<script>
import { ElMessage } from 'element-plus';
import {
    archiveNotification,
    listNotifications,
    markAllNotificationsRead,
    markNotificationRead,
} from '@/api/notifications';
import { downloadTenantFile } from '@/api/files';
import { useAuthStore } from '@/stores/auth.js';
import { formatDateTime } from '@/utils/format.js';

export default {
    name: 'TenantNotificationDrawer',
    data() {
        return {
            auth: useAuthStore(),
            visible: false,
            loading: false,
            items: [],
            total: 0,
            unread: 0,
            pageSize: 20,
        };
    },
    methods: {
        formatDateTime,
        tenantId() {
            return this.auth.currentTenant?.tenant_id ?? this.auth.tenants?.[0]?.id ?? null;
        },
        open() {
            this.visible = true;
            this.items = [];
            this.total = 0;
            this.load(true);
        },
        async load(reset = false) {
            if (this.loading) return;
            this.loading = true;
            try {
                const offset = reset ? 0 : this.items.length;
                const tenantId = this.tenantId();
                if (!tenantId) return;
                const response = await listNotifications(tenantId, {
                    limit: this.pageSize,
                    offset,
                });
                const result = response.data.data;
                this.items = reset ? result.items ?? [] : [...this.items, ...(result.items ?? [])];
                this.total = Number(result.total ?? 0);
                this.unread = Number(result.unread ?? 0);
                this.$emit('changed', this.unread);
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '通知加载失败');
            } finally {
                this.loading = false;
            }
        },
        loadMore() {
            this.load(false);
        },
        async markRead(item) {
            try {
                await markNotificationRead(this.tenantId(), item.id);
                item.read_at = new Date().toISOString();
                this.unread = Math.max(0, this.unread - 1);
                this.$emit('changed', this.unread);
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '操作失败');
            }
        },
        async readAll() {
            try {
                await markAllNotificationsRead(this.tenantId());
                this.items = this.items.map((item) => ({
                    ...item,
                    read_at: item.read_at ?? new Date().toISOString(),
                }));
                this.unread = 0;
                this.$emit('changed', 0);
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '操作失败');
            }
        },
        async archive(item) {
            try {
                await archiveNotification(this.tenantId(), item.id);
                this.items = this.items.filter((row) => row.id !== item.id);
                this.total = Math.max(0, this.total - 1);
                if (!item.read_at) {
                    this.unread = Math.max(0, this.unread - 1);
                    this.$emit('changed', this.unread);
                }
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '操作失败');
            }
        },
        async openAction(item) {
            if (item.action_type === 'announcement.export') {
                this.downloadExport(item);
                return;
            }
            if (item.action_type === 'platform.outbox') {
                this.visible = false;
                this.$router.push({ name: 'outbox' });
                return;
            }
            if (item.action_type === 'iot.alert') {
                const data =
                    typeof item.action_data === 'string'
                        ? JSON.parse(item.action_data || '{}')
                        : item.action_data ?? {};
                this.visible = false;
                this.$router.push({
                    path: '/iot/alerts',
                    query: data.alert_id ? { alert_id: data.alert_id } : {},
                });
                if (!item.read_at) await this.markRead(item);
            }
        },
        async downloadExport(item) {
            const data =
                typeof item.action_data === 'string'
                    ? JSON.parse(item.action_data || '{}')
                    : item.action_data ?? {};
            if (!data.file_id) {
                this.visible = false;
                this.$router.push({ name: 'announcements' });
                return;
            }
            try {
                const tenantId = data.tenant_id || this.tenantId();
                const response = await downloadTenantFile(tenantId, 'tenant', data.file_id);
                this.downloadBlob(data.file_name || 'announcement-reads.csv', response.data);
                if (!item.read_at) await this.markRead(item);
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '导出文件已过期或下载失败');
            }
        },
        downloadBlob(filename, blob) {
            const url = URL.createObjectURL(blob);
            const link = document.createElement('a');
            link.href = url;
            link.download = filename;
            link.click();
            URL.revokeObjectURL(url);
        },
    },
};
</script>

<style scoped>
.drawer-head {
    display: flex;
    align-items: center;
    justify-content: space-between;
}
.drawer-title {
    font-size: 16px;
    font-weight: 600;
    color: #303133;
}
.notification-list {
    min-height: 120px;
}
.empty {
    padding: 60px 0;
    text-align: center;
    font-size: 13px;
    color: #909399;
}
.notification-item {
    display: flex;
    gap: 12px;
    justify-content: space-between;
    padding: 14px 0;
    border-bottom: 1px solid var(--app-border, #ebeef5);
}
.notification-item.unread {
    background: rgba(64, 158, 255, 0.04);
}
.notification-title {
    display: flex;
    align-items: center;
    gap: 6px;
    font-size: 14px;
    font-weight: 600;
    color: #303133;
}
.dot {
    width: 7px;
    height: 7px;
    border-radius: 50%;
    background: #409eff;
}
.notification-body {
    margin-top: 6px;
    font-size: 13px;
    line-height: 1.6;
    color: #606266;
    white-space: pre-wrap;
    word-break: break-word;
}
.notification-meta {
    display: flex;
    gap: 10px;
    margin-top: 6px;
    font-size: 12px;
    color: #909399;
}
.notification-actions {
    display: flex;
    flex-direction: column;
    align-items: flex-end;
    gap: 2px;
    flex: none;
}
.load-more {
    padding-top: 12px;
    text-align: center;
}
</style>
