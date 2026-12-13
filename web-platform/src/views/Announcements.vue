<template>
    <div class="announcement-page">
        <div class="page-head">
            <div>
                <h2>公告</h2>
                <p>平台公告面向平台成员或租户；发布后可按时间生效，撤回后立即隐藏。</p>
            </div>
            <el-button @click="load">刷新</el-button>
        </div>

        <el-card shadow="never">
            <template #header><div class="card-title">平台公告</div></template>
            <div v-if="!feed.length" class="empty">暂无平台公告</div>
            <div v-for="item in feed" :key="item.id" class="announcement-item" :class="{ unread: !item.read_at }">
                <div>
                    <div class="announcement-title">
                        <span v-if="!item.read_at" class="dot"></span>{{ item.title }}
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
                    <span class="card-title">公告管理</span>
                    <div>
                        <el-button v-if="canCleanup" size="small" @click="cleanup">清理过期公告</el-button>
                        <el-button type="primary" size="small" @click="openCreate">新建公告</el-button>
                    </div>
                </div>
            </template>

            <el-table :data="managed" size="small">
                <el-table-column prop="title" label="标题" min-width="180" />
                <el-table-column prop="audience" label="受众" width="130" />
                <el-table-column label="状态" width="90">
                    <template #default="{ row }">
                        <el-tag :type="row.status === 'published' ? 'success' : row.status === 'draft' ? 'warning' : 'info'" size="small">
                            {{ row.status }}
                        </el-tag>
                    </template>
                </el-table-column>
                <el-table-column prop="read_count" label="已读人数" width="90" />
                <el-table-column label="发布时间" min-width="160">
                    <template #default="{ row }">{{ formatDateTime(row.publish_at) || '-' }}</template>
                </el-table-column>
                <el-table-column label="操作" width="220">
                    <template #default="{ row }">
                        <el-button v-if="row.status === 'draft'" link type="primary" @click="openEdit(row)">编辑</el-button>
                        <el-button v-if="row.status === 'draft'" link type="primary" @click="publish(row)">发布</el-button>
                        <el-button v-if="row.status === 'published'" link type="warning" @click="withdraw(row)">撤回</el-button>
                        <el-button v-if="row.status === 'published' && canSendEmail" link type="primary" @click="sendEmail(row)">发送邮件</el-button>
                        <el-button link type="info" @click="openStats(row)">统计</el-button>
                        <el-button v-if="canExport" link type="info" @click="exportReads(row)">导出阅读</el-button>
                    </template>
                </el-table-column>
            </el-table>
        </el-card>

        <el-dialog v-model="dialogVisible" :title="form.id ? '编辑平台公告' : '新建平台公告'" width="620px">
            <el-form :model="form" label-width="80px">
                <el-form-item label="标题" required>
                    <el-input v-model="form.title" maxlength="200" />
                </el-form-item>
                <el-form-item label="正文" required>
                    <el-input v-model="form.body" type="textarea" :rows="6" maxlength="65536" />
                </el-form-item>
                <el-form-item label="受众" required>
                    <el-select v-model="form.audience" class="full-width">
                        <el-option label="平台成员" value="platform" />
                        <el-option label="全部租户" value="all_tenants" />
                        <el-option label="指定租户" value="selected_tenants" />
                    </el-select>
                </el-form-item>
                <el-form-item v-if="form.audience === 'selected_tenants'" label="租户">
                    <el-select v-model="form.tenant_ids" multiple filterable class="full-width" placeholder="选择目标租户">
                        <el-option v-for="tenant in tenants" :key="tenant.id" :label="`${tenant.name}（${tenant.code}）`" :value="tenant.id" />
                    </el-select>
                </el-form-item>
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

        <el-drawer v-model="statsVisible" title="公告阅读统计" size="620px">
            <div v-if="stats">
                <el-descriptions :column="2" border size="small">
                    <el-descriptions-item label="公告">{{ stats.title }}</el-descriptions-item>
                    <el-descriptions-item label="受众">{{ stats.audience }}</el-descriptions-item>
                    <el-descriptions-item label="平台阅读">{{ stats.platform_read_count }}</el-descriptions-item>
                    <el-descriptions-item label="租户阅读">{{ stats.tenant_read_count }}</el-descriptions-item>
                </el-descriptions>
                <h4>租户阅读情况</h4>
                <el-table :data="stats.tenant_stats" size="small" max-height="420">
                    <el-table-column prop="name" label="租户" min-width="140" />
                    <el-table-column prop="code" label="编码" min-width="130" />
                    <el-table-column prop="member_count" label="有效成员" width="90" />
                    <el-table-column prop="read_count" label="已读" width="80" />
                </el-table>
            </div>
        </el-drawer>
    </div>
</template>

<script>
import { ElMessage } from 'element-plus';
import {
    createAnnouncement,
    getAnnouncementFeed,
    cleanupAnnouncements,
    exportAnnouncementReads,
    getAnnouncementStats,
    listManagedAnnouncements,
    markAnnouncementRead,
    publishAnnouncement,
    sendAnnouncementEmail,
    updateAnnouncement,
    withdrawAnnouncement,
} from '@/api/announcements';
import { listTenants } from '@/api/platform';
import { useAuthStore } from '@/stores/auth.js';
import { formatDateTime } from '@/utils/format.js';

export default {
    name: 'PlatformAnnouncements',
    data() {
        return {
            auth: useAuthStore(),
            feed: [],
            managed: [],
            tenants: [],
            dialogVisible: false,
            saving: false,
            form: { id: null, version: 1, title: '', body: '', audience: 'platform', tenant_ids: [], publish_at: null, expires_at: null },
            statsVisible: false,
            stats: null,
        };
    },
    computed: {
        canManage() {
            return this.auth.permissions.includes('platform:announcement:list');
        },
        canExport() {
            return this.auth.permissions.includes('platform:announcement:export');
        },
        canCleanup() {
            return this.auth.permissions.includes('platform:announcement:cleanup');
        },
        canSendEmail() {
            return this.auth.permissions.includes('platform:announcement:send_email');
        },
    },
    mounted() {
        this.load();
    },
    methods: {
        formatDateTime,
        async load() {
            try {
                const feed = await getAnnouncementFeed();
                this.feed = feed.data.data.items ?? [];
                if (this.canManage) {
                    const managed = await listManagedAnnouncements({ limit: 100, offset: 0 });
                    this.managed = managed.data.data.items ?? [];
                    const tenants = await listTenants({ limit: 100, offset: 0 });
                    this.tenants = tenants.data.data.items ?? [];
                }
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '公告加载失败');
            }
        },
        openCreate() {
            this.form = { id: null, version: 1, title: '', body: '', audience: 'platform', tenant_ids: [], publish_at: null, expires_at: null };
            this.dialogVisible = true;
        },
        openEdit(row) {
            this.form = {
                id: row.id,
                version: row.version,
                title: row.title,
                body: row.body,
                audience: row.audience,
                tenant_ids: row.target_tenant_ids ?? [],
                publish_at: row.publish_at ? new Date(row.publish_at) : null,
                expires_at: row.expires_at ? new Date(row.expires_at) : null,
            };
            this.dialogVisible = true;
        },
        payload() {
            return {
                title: this.form.title.trim(),
                body: this.form.body,
                audience: this.form.audience,
                tenant_ids: this.form.audience === 'selected_tenants' ? this.form.tenant_ids : [],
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
                    ? await updateAnnouncement(this.form.id, {
                        ...this.payload(),
                        version: this.form.version,
                    })
                    : await createAnnouncement(this.payload());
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
                const response = await publishAnnouncement(row.id, row.version);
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
                const response = await withdrawAnnouncement(row.id, row.version);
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
        async openStats(row) {
            try {
                const response = await getAnnouncementStats(row.id);
                this.stats = response.data.data;
                this.statsVisible = true;
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '统计加载失败');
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
                const response = await exportAnnouncementReads(row.id);
                const data = response.data.data;
                if (!data.ok) {
                    ElMessage.error(data.error ?? '导出失败');
                    return;
                }
                this.downloadCsv(
                    `announcement-${row.id}-reads.csv`,
                    ['上下文', '租户编码', '租户名称', '用户 ID', '用户名', '显示名称', '阅读时间'],
                    (data.rows ?? []).map((item) => [
                        item.context_type,
                        item.tenant_code,
                        item.tenant_name,
                        item.user_id,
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
                const response = await sendAnnouncementEmail(row.id);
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
        async cleanup() {
            try {
                const response = await cleanupAnnouncements();
                const data = response.data.data;
                if (!data.ok) {
                    ElMessage.error(data.error ?? '清理失败');
                    return;
                }
                ElMessage.success(`已清理平台公告 ${data.platform_deleted} 条，租户公告 ${data.tenant_deleted} 条`);
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '清理失败');
            }
        },
        async markRead(item) {
            try {
                await markAnnouncementRead(item.id);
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
