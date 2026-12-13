<template>
    <div class="announcement-page">
        <div class="page-head">
            <div>
                <h2>公告</h2>
                <p>查看平台公告和本租户公告；管理员可发布租户公告。</p>
            </div>
            <el-button @click="load">刷新</el-button>
        </div>

        <el-card shadow="never">
            <template #header><div class="card-title">公告列表</div></template>
            <div v-if="!feed.length" class="empty">暂无公告</div>
            <div v-for="item in feed" :key="`${item.source}-${item.id}`" class="announcement-item" :class="{ unread: !item.read_at }">
                <div>
                    <div class="announcement-title">
                        <span v-if="!item.read_at" class="dot"></span>{{ item.title }}
                        <el-tag size="small" :type="item.source === 'platform' ? 'primary' : 'success'">
                            {{ item.source === 'platform' ? '平台' : '租户' }}
                        </el-tag>
                    </div>
                    <div class="announcement-body">{{ item.body }}</div>
                    <div class="announcement-meta">{{ formatDateTime(item.published_at) }}</div>
                </div>
                <el-button v-if="!item.read_at" link type="primary" @click="markRead(item)">标为已读</el-button>
            </div>
        </el-card>

        <el-card v-if="canManage" shadow="never">
            <template #header>
                <div class="manage-head">
                    <span class="card-title">租户公告管理</span>
                    <el-button type="primary" size="small" @click="openCreate">新建租户公告</el-button>
                </div>
            </template>
            <el-table :data="managed" size="small">
                <el-table-column prop="title" label="标题" min-width="180" />
                <el-table-column label="状态" width="90">
                    <template #default="{ row }">
                        <el-tag :type="row.status === 'published' ? 'success' : row.status === 'draft' ? 'warning' : 'info'" size="small">{{ row.status }}</el-tag>
                    </template>
                </el-table-column>
                <el-table-column prop="read_count" label="已读人数" width="90" />
                <el-table-column label="发布时间" min-width="160">
                    <template #default="{ row }">{{ formatDateTime(row.publish_at) || '-' }}</template>
                </el-table-column>
                <el-table-column label="操作" width="180">
                    <template #default="{ row }">
                        <el-button v-if="row.status === 'draft'" link type="primary" @click="openEdit(row)">编辑</el-button>
                        <el-button v-if="row.status === 'draft'" link type="primary" @click="publish(row)">发布</el-button>
                        <el-button v-if="row.status === 'published'" link type="warning" @click="withdraw(row)">撤回</el-button>
                        <el-button v-if="row.status === 'published' && canSendEmail" link type="primary" @click="sendEmail(row)">发送邮件</el-button>
                        <el-button v-if="canExport" link type="info" @click="exportReads(row)">导出阅读</el-button>
                    </template>
                </el-table-column>
            </el-table>
        </el-card>

        <el-dialog v-model="dialogVisible" :title="form.id ? '编辑租户公告' : '新建租户公告'" width="620px">
            <el-form :model="form" label-width="70px">
                <el-form-item label="标题" required><el-input v-model="form.title" maxlength="200" /></el-form-item>
                <el-form-item label="正文" required><el-input v-model="form.body" type="textarea" :rows="6" /></el-form-item>
                <el-form-item label="发布时间">
                    <el-date-picker v-model="form.publish_at" type="datetime" placeholder="留空则发布时立即生效" class="full-width" />
                </el-form-item>
                <el-form-item label="过期时间">
                    <el-date-picker v-model="form.expires_at" type="datetime" placeholder="可选" class="full-width" />
                </el-form-item>
            </el-form>
            <template #footer>
                <el-button @click="dialogVisible = false">取消</el-button>
                <el-button type="primary" :loading="saving" @click="saveDraft">
                    {{ form.id ? '保存修改' : '保存草稿' }}
                </el-button>
            </template>
        </el-dialog>
    </div>
</template>

<script>
import { ElMessage } from 'element-plus';
import {
    createAnnouncement,
    exportAnnouncementReads,
    listAnnouncements,
    listManagedAnnouncements,
    markAnnouncementRead,
    publishAnnouncement,
    sendAnnouncementEmail,
    updateAnnouncement,
    withdrawAnnouncement,
} from '@/api/announcements';
import { useAuthStore } from '@/stores/auth.js';
import { formatDateTime } from '@/utils/format.js';

export default {
    name: 'TenantAnnouncements',
    data() {
        return {
            auth: useAuthStore(),
            feed: [],
            managed: [],
            dialogVisible: false,
            saving: false,
            form: { id: null, version: 1, title: '', body: '', publish_at: null, expires_at: null },
        };
    },
    computed: {
        tenantId() {
            return this.auth.currentTenant?.tenant_id ?? this.auth.tenants?.[0]?.id ?? null;
        },
        canManage() {
            return this.auth.permissions.includes('tenant:announcement:list');
        },
        canExport() {
            return this.auth.permissions.includes('tenant:announcement:export');
        },
        canSendEmail() {
            return this.auth.permissions.includes('tenant:announcement:send_email');
        },
    },
    mounted() {
        this.load();
    },
    methods: {
        formatDateTime,
        async load() {
            if (!this.tenantId) return;
            try {
                const response = await listAnnouncements(this.tenantId);
                const data = response.data.data;
                this.feed = [
                    ...(data.platform_items ?? []).map((item) => ({ ...item, source: 'platform' })),
                    ...(data.tenant_items ?? []).map((item) => ({ ...item, source: 'tenant' })),
                ].sort((a, b) => String(b.published_at).localeCompare(String(a.published_at)));
                if (this.canManage) {
                    const managed = await listManagedAnnouncements(this.tenantId, { limit: 100, offset: 0 });
                    this.managed = managed.data.data.items ?? [];
                }
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '公告加载失败');
            }
        },
        openCreate() {
            this.form = { id: null, version: 1, title: '', body: '', publish_at: null, expires_at: null };
            this.dialogVisible = true;
        },
        openEdit(row) {
            this.form = {
                id: row.id,
                version: row.version,
                title: row.title,
                body: row.body,
                publish_at: row.publish_at ? new Date(row.publish_at) : null,
                expires_at: row.expires_at ? new Date(row.expires_at) : null,
            };
            this.dialogVisible = true;
        },
        payload() {
            return {
                title: this.form.title.trim(),
                body: this.form.body,
                publish_at: this.form.publish_at ? new Date(this.form.publish_at).toISOString() : null,
                expires_at: this.form.expires_at ? new Date(this.form.expires_at).toISOString() : null,
            };
        },
        async saveDraft() {
            if (!this.form.title.trim() || !this.form.body.trim()) {
                ElMessage.warning('请填写标题和正文');
                return;
            }
            this.saving = true;
            try {
                const response = this.form.id
                    ? await updateAnnouncement(this.tenantId, this.form.id, {
                        ...this.payload(),
                        version: this.form.version,
                    })
                    : await createAnnouncement(this.tenantId, this.payload());
                if (!response.data.data.ok) {
                    ElMessage.error(response.data.data.error ?? '创建失败');
                    return;
                }
                ElMessage.success(this.form.id ? '草稿已更新' : '草稿已创建');
                this.dialogVisible = false;
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '创建失败');
            } finally {
                this.saving = false;
            }
        },
        async publish(row) {
            try {
                const response = await publishAnnouncement(this.tenantId, row.id, row.version);
                if (!response.data.data.ok) {
                    ElMessage.error(response.data.data.error ?? '发布失败');
                    return;
                }
                ElMessage.success('公告已发布');
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '发布失败');
            }
        },
        async withdraw(row) {
            try {
                const response = await withdrawAnnouncement(this.tenantId, row.id, row.version);
                if (!response.data.data.ok) {
                    ElMessage.error(response.data.data.error ?? '撤回失败');
                    return;
                }
                ElMessage.success('公告已撤回');
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '撤回失败');
            }
        },
        downloadCsv(filename, headers, rows) {
            const escape = (value) => `"${String(value ?? '').replaceAll('"', '""')}"`;
            const csv = '\uFEFF' + [headers, ...rows].map((row) => row.map(escape).join(',')).join('\n');
            const blob = new Blob([csv], { type: 'text/csv;charset=utf-8;' });
            const url = URL.createObjectURL(blob);
            const link = document.createElement('a');
            link.href = url;
            link.download = filename;
            link.click();
            URL.revokeObjectURL(url);
        },
        async exportReads(row) {
            try {
                const response = await exportAnnouncementReads(this.tenantId, row.id);
                const data = response.data.data;
                if (!data.ok) {
                    ElMessage.error(data.error ?? '导出失败');
                    return;
                }
                this.downloadCsv(
                    `tenant-announcement-${row.id}-reads.csv`,
                    ['成员 ID', '用户名', '显示名称', '阅读时间'],
                    (data.rows ?? []).map((item) => [
                        item.member_id,
                        item.username,
                        item.display_name,
                        item.read_at,
                    ]),
                );
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '导出失败');
            }
        },
        async sendEmail(row) {
            try {
                const response = await sendAnnouncementEmail(this.tenantId, row.id);
                const data = response.data.data;
                if (!data.ok) {
                    ElMessage.error(data.error ?? '邮件入队失败');
                    return;
                }
                ElMessage.success(`已加入邮件队列：${data.queued} 个收件人`);
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '邮件入队失败');
            }
        },
        async markRead(item) {
            try {
                await markAnnouncementRead(this.tenantId, item.source, item.id);
                item.read_at = new Date().toISOString();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '操作失败');
            }
        },
    },
};
</script>

<style scoped>
.announcement-page { display: flex; flex-direction: column; gap: 16px; }
.page-head { display: flex; justify-content: space-between; align-items: flex-start; }
.page-head h2 { margin: 0; font-size: 20px; color: #1f2d3d; }
.page-head p { margin: 6px 0 0; font-size: 13px; color: #909399; }
.card-title { font-weight: 600; }
.manage-head { display: flex; justify-content: space-between; align-items: center; }
.empty { padding: 30px 0; text-align: center; font-size: 13px; color: #909399; }
.announcement-item { display: flex; justify-content: space-between; gap: 16px; padding: 14px 0; border-bottom: 1px solid var(--app-border, #ebeef5); }
.announcement-item.unread { background: rgba(64, 158, 255, 0.04); }
.announcement-title { display: flex; align-items: center; gap: 6px; font-size: 15px; font-weight: 600; color: #303133; }
.dot { width: 7px; height: 7px; border-radius: 50%; background: #409eff; }
.announcement-body { margin-top: 6px; white-space: pre-wrap; font-size: 13px; line-height: 1.7; color: #606266; }
.announcement-meta { margin-top: 6px; font-size: 12px; color: #909399; }
.full-width { width: 100%; }
</style>
