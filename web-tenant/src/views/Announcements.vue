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
                <div class="announcement-main">
                    <div class="announcement-title">
                        <span v-if="!item.read_at" class="dot"></span>
                        <el-link type="primary" :underline="false" @click="openFeedDetail(item)">{{ item.title }}</el-link>
                        <el-tag size="small" :type="item.source === 'platform' ? 'primary' : 'success'">
                            {{ item.source === 'platform' ? '平台' : '租户' }}
                        </el-tag>
                        <el-tag v-if="item.attachments?.length" size="small" type="info">
                            附件 {{ item.attachments.length }}
                        </el-tag>
                    </div>
                    <div class="announcement-body markdown-body" v-html="renderBody(item.body)"></div>
                    <div class="announcement-meta">{{ formatDateTime(item.published_at) }}</div>
                    <div v-if="item.attachments?.length" class="attachment-list">
                        <div v-for="file in item.attachments" :key="file.file_id" class="attachment-line">
                            <el-link type="primary" :underline="false" @click="downloadAttachment(file, item.source)">
                                {{ file.name }}（{{ formatBytes(file.size_bytes) }}）
                            </el-link>
                            <el-button v-if="canPreview(file)" link type="primary" @click="openPreview(file, item.source)">预览</el-button>
                        </div>
                    </div>
                </div>
                <div class="announcement-actions">
                    <el-button link type="info" @click="openFeedDetail(item)">详情</el-button>
                    <el-button v-if="!item.read_at" link type="primary" @click="markRead(item)">标为已读</el-button>
                </div>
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
                        <el-tag :type="statusTagType(row.status)" size="small">{{ statusLabel(row.status) }}</el-tag>
                    </template>
                </el-table-column>
                <el-table-column label="已读/成员" width="110">
                    <template #default="{ row }">{{ row.read_count ?? 0 }} / {{ row.member_count ?? 0 }}</template>
                </el-table-column>
                <el-table-column label="附件" width="70">
                    <template #default="{ row }">{{ row.attachments?.length ?? 0 }}</template>
                </el-table-column>
                <el-table-column label="发布时间" min-width="160">
                    <template #default="{ row }">{{ formatDateTime(row.publish_at) || '-' }}</template>
                </el-table-column>
                <el-table-column label="操作" width="340">
                    <template #default="{ row }">
                        <el-button v-if="row.status === 'draft'" link type="primary" @click="openEdit(row)">编辑</el-button>
                        <el-button v-if="row.status === 'draft'" link type="primary" @click="publish(row)">发布</el-button>
                        <el-button v-if="row.status === 'published'" link type="warning" @click="withdraw(row)">撤回</el-button>
                        <el-button v-if="row.status === 'published' && canSendEmail" link type="primary" @click="sendEmail(row)">发送邮件</el-button>
                        <el-button v-if="canSendEmail" link type="info" @click="openMailStats(row)">邮件统计</el-button>
                        <el-button link type="info" @click="openStats(row)">详情</el-button>
                        <el-button v-if="canExport" link type="info" @click="exportReads(row)">导出阅读</el-button>
                    </template>
                </el-table-column>
            </el-table>
        </el-card>

        <el-dialog v-model="dialogVisible" :title="form.id ? '编辑租户公告' : '新建租户公告'" width="640px">
            <el-form :model="form" label-width="70px">
                <el-form-item label="标题" required><el-input v-model="form.title" maxlength="200" /></el-form-item>
                <el-form-item label="正文" required>
                    <el-input v-model="form.body" type="textarea" :rows="6" />
                    <div class="hint">支持安全 Markdown：标题、列表、引用、粗体、斜体、代码和 http(s) 链接；不支持 HTML 和图片。</div>
                    <div v-if="form.body.trim()" class="markdown-preview">
                        <div class="preview-label">预览</div>
                        <div class="markdown-body" v-html="renderBody(form.body)"></div>
                    </div>
                </el-form-item>
                <el-form-item label="发布时间">
                    <el-date-picker v-model="form.publish_at" type="datetime" placeholder="留空则发布时立即生效" class="full-width" />
                </el-form-item>
                <el-form-item label="过期时间">
                    <el-date-picker v-model="form.expires_at" type="datetime" placeholder="可选" class="full-width" />
                </el-form-item>
                <el-form-item label="附件">
                    <div class="attachment-editor">
                        <el-upload
                            :auto-upload="true"
                            :show-file-list="false"
                            :http-request="uploadAttachment"
                            :disabled="uploading"
                            accept=".pdf,.png,.jpg,.jpeg,.webp,.txt,.md,.csv,.doc,.docx,.xls,.xlsx,.ppt,.pptx,.zip"
                        >
                            <el-button size="small" :loading="uploading">上传附件</el-button>
                        </el-upload>
                        <span class="hint">支持 PDF、图片、Office、文本和 ZIP，单个不超过 20 MB，最多 10 个。</span>
                        <div v-if="form.attachments.length" class="attachment-list">
                            <div v-for="(file, index) in form.attachments" :key="file.file_id" class="attachment-row">
                                <span>{{ file.name }}（{{ formatBytes(file.size_bytes) }}）</span>
                                <el-button v-if="canPreview(file)" link type="primary" @click="openPreview(file, 'tenant')">预览</el-button>
                                <el-button link type="danger" @click="removeAttachment(index)">移除</el-button>
                            </div>
                        </div>
                    </div>
                </el-form-item>
            </el-form>
            <template #footer>
                <el-button @click="dialogVisible = false">取消</el-button>
                <el-button type="primary" :loading="saving" @click="saveDraft">
                    {{ form.id ? '保存修改' : '保存草稿' }}
                </el-button>
            </template>
        </el-dialog>

        <el-drawer v-model="feedDetailVisible" title="公告详情" size="560px">
            <div v-if="feedDetail">
                <h3 class="detail-title">{{ feedDetail.title }}</h3>
                <el-tag size="small" :type="feedDetail.source === 'platform' ? 'primary' : 'success'" class="detail-tag">
                    {{ feedDetail.source === 'platform' ? '平台公告' : '租户公告' }}
                </el-tag>
                <div class="announcement-meta">发布时间：{{ formatDateTime(feedDetail.published_at) }}</div>
                <p class="detail-body markdown-body" v-html="renderBody(feedDetail.body)"></p>
                <template v-if="feedDetail.attachments?.length">
                    <h4>附件</h4>
                    <div class="attachment-list">
                        <div v-for="file in feedDetail.attachments" :key="file.file_id" class="attachment-line">
                            <el-link type="primary" :underline="false" @click="downloadAttachment(file, feedDetail.source)">
                                {{ file.name }}（{{ formatBytes(file.size_bytes) }}）
                            </el-link>
                            <el-button v-if="canPreview(file)" link type="primary" @click="openPreview(file, feedDetail.source)">预览</el-button>
                        </div>
                    </div>
                </template>
            </div>
        </el-drawer>

        <el-drawer v-model="statsVisible" title="公告详情与阅读统计" size="640px">
            <div v-if="stats">
                <el-descriptions :column="2" border size="small">
                    <el-descriptions-item label="公告">{{ stats.title }}</el-descriptions-item>
                    <el-descriptions-item label="状态">
                        <el-tag :type="statusTagType(stats.status)" size="small">{{ statusLabel(stats.status) }}</el-tag>
                    </el-descriptions-item>
                    <el-descriptions-item label="发布时间">{{ formatDateTime(stats.publish_at) || '-' }}</el-descriptions-item>
                    <el-descriptions-item label="过期时间">{{ formatDateTime(stats.expires_at) || '永久有效' }}</el-descriptions-item>
                    <el-descriptions-item label="已读成员">{{ stats.read_count }}</el-descriptions-item>
                    <el-descriptions-item label="有效成员">{{ stats.member_count }}</el-descriptions-item>
                </el-descriptions>
                <h4>正文</h4>
                <div class="detail-body markdown-body" v-html="renderBody(stats.body)"></div>
                <template v-if="stats.attachments?.length">
                    <h4>附件</h4>
                    <div class="attachment-list">
                        <div v-for="file in stats.attachments" :key="file.file_id" class="attachment-line">
                            <el-link type="primary" :underline="false" @click="downloadAttachment(file, 'tenant')">
                                {{ file.name }}（{{ formatBytes(file.size_bytes) }}）
                            </el-link>
                            <el-button v-if="canPreview(file)" link type="primary" @click="openPreview(file, 'tenant')">预览</el-button>
                        </div>
                    </div>
                </template>
                <h4>阅读记录（最多 100 条）</h4>
                <el-table :data="stats.recent_reads" size="small" max-height="360">
                    <el-table-column label="成员" min-width="140">
                        <template #default="{ row }">{{ row.display_name || row.username || row.member_id }}</template>
                    </el-table-column>
                    <el-table-column prop="username" label="用户名" min-width="140" />
                    <el-table-column label="阅读时间" min-width="160">
                        <template #default="{ row }">{{ formatDateTime(row.read_at) }}</template>
                    </el-table-column>
                </el-table>
            </div>
        </el-drawer>

        <el-dialog
            v-model="previewVisible"
            :title="preview?.name ?? '附件预览'"
            width="80%"
            top="6vh"
            @closed="clearPreview"
        >
            <img v-if="preview?.kind === 'image'" :src="preview.url" :alt="preview.name" class="preview-image" />
            <iframe v-else-if="preview?.kind === 'pdf'" :src="preview.url" class="preview-frame" title="附件预览"></iframe>
            <pre v-else-if="preview?.kind === 'text'" class="preview-text">{{ preview.text }}</pre>
            <div v-else class="empty">该格式暂不支持在线预览，请下载后查看。</div>
        </el-dialog>

        <el-drawer v-model="mailStatsVisible" title="邮件发送统计" size="640px">
            <div v-if="mailStats">
                <el-descriptions :column="2" border size="small">
                    <el-descriptions-item label="公告">{{ mailStats.title }}</el-descriptions-item>
                    <el-descriptions-item label="最近创建">{{ formatDateTime(mailStats.stats.last_created_at) || '-' }}</el-descriptions-item>
                    <el-descriptions-item label="收件任务">{{ mailStats.stats.total }}</el-descriptions-item>
                    <el-descriptions-item label="累计尝试">{{ mailStats.stats.total_attempts }}</el-descriptions-item>
                    <el-descriptions-item label="已发送">{{ mailStats.stats.succeeded }}</el-descriptions-item>
                    <el-descriptions-item label="待发送">{{ mailStats.stats.pending }}</el-descriptions-item>
                    <el-descriptions-item label="发送中">{{ mailStats.stats.processing }}</el-descriptions-item>
                    <el-descriptions-item label="失败/死信">{{ mailStats.stats.dead }}</el-descriptions-item>
                </el-descriptions>
                <h4>最近发送任务（最多 100 条）</h4>
                <el-table :data="mailStats.recent" size="small" max-height="420">
                    <el-table-column prop="recipient" label="收件人" min-width="140" />
                    <el-table-column label="状态" width="90">
                        <template #default="{ row }">
                            <el-tag :type="mailStatusTag(row.status)" size="small">{{ mailStatusLabel(row.status) }}</el-tag>
                        </template>
                    </el-table-column>
                    <el-table-column prop="attempts" label="尝试" width="70" />
                    <el-table-column label="错误" min-width="140">
                        <template #default="{ row }">{{ row.error_code || '-' }}</template>
                    </el-table-column>
                    <el-table-column label="创建时间" min-width="160">
                        <template #default="{ row }">{{ formatDateTime(row.created_at) }}</template>
                    </el-table-column>
                </el-table>
            </div>
        </el-drawer>
    </div>
</template>

<script>
import { ElMessage } from 'element-plus';
import {
    createAnnouncement,
    createAnnouncementExport,
    getAnnouncementEmailStats,
    getAnnouncementExport,
    getAnnouncementStats,
    listAnnouncements,
    listManagedAnnouncements,
    markAnnouncementRead,
    publishAnnouncement,
    sendAnnouncementEmail,
    updateAnnouncement,
    withdrawAnnouncement,
} from '@/api/announcements';
import {
    downloadTenantFile,
    setTenantAnnouncementAttachments,
    uploadTenantFile,
} from '@/api/files';
import { useAuthStore } from '@/stores/auth.js';
import { formatDateTime } from '@/utils/format.js';
import { renderMarkdown } from '@/utils/markdown.js';
import { formatBytes, previewKind, statusLabel, statusTagType } from '@/utils/announcements.js';

function emptyForm() {
    return {
        id: null,
        version: 1,
        title: '',
        body: '',
        publish_at: null,
        expires_at: null,
        attachments: [],
    };
}

export default {
    name: 'TenantAnnouncements',
    data() {
        return {
            auth: useAuthStore(),
            feed: [],
            managed: [],
            dialogVisible: false,
            saving: false,
            uploading: false,
            form: emptyForm(),
            statsVisible: false,
            stats: null,
            feedDetailVisible: false,
            feedDetail: null,
            previewVisible: false,
            preview: null,
            mailStatsVisible: false,
            mailStats: null,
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
        formatBytes,
        statusLabel,
        statusTagType,
        renderBody(value) {
            return renderMarkdown(value);
        },
        canPreview(file) {
            return Boolean(previewKind(file.content_type, file.name));
        },
        async openPreview(file, source) {
            const kind = previewKind(file.content_type, file.name);
            if (!kind) {
                ElMessage.info('该格式暂不支持在线预览，请下载后查看');
                return;
            }
            try {
                const response = await downloadTenantFile(this.tenantId, source, file.file_id);
                const blob = response.data;
                if (kind === 'text') {
                    this.preview = { kind, name: file.name, text: await blob.text() };
                } else {
                    this.preview = { kind, name: file.name, url: URL.createObjectURL(blob) };
                }
                this.previewVisible = true;
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '预览加载失败');
            }
        },
        clearPreview() {
            if (this.preview?.url) URL.revokeObjectURL(this.preview.url);
            this.preview = null;
        },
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
            this.form = emptyForm();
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
                attachments: (row.attachments ?? []).map((item) => ({ ...item })),
            };
            this.dialogVisible = true;
        },
        openFeedDetail(item) {
            this.feedDetail = item;
            this.feedDetailVisible = true;
        },
        async uploadAttachment(options) {
            this.uploading = true;
            try {
                const response = await uploadTenantFile(this.tenantId, options.file);
                const data = response.data.data;
                if (!data.ok) {
                    ElMessage.error(data.error ?? '上传失败');
                    return;
                }
                this.form.attachments.push({
                    file_id: data.file_id,
                    name: data.original_name,
                    size_bytes: data.size_bytes,
                });
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '上传失败');
            } finally {
                this.uploading = false;
            }
        },
        removeAttachment(index) {
            this.form.attachments.splice(index, 1);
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
                const data = response.data.data;
                if (!data.ok) {
                    ElMessage.error(data.error ?? '创建失败');
                    return;
                }
                const announcementId = this.form.id ?? data.announcement_id;
                const bound = await setTenantAnnouncementAttachments(
                    this.tenantId,
                    announcementId,
                    this.form.attachments.map((file) => file.file_id),
                );
                if (!bound.data.data.ok) {
                    ElMessage.error(bound.data.data.error ?? '附件保存失败');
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
        async openStats(row) {
            this.stats = null;
            this.statsVisible = true;
            try {
                const response = await getAnnouncementStats(this.tenantId, row.id);
                this.stats = response.data.data;
            } catch (error) {
                this.statsVisible = false;
                ElMessage.error(error.response?.data?.code ?? '统计加载失败');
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
        async downloadAttachment(file, source) {
            try {
                const response = await downloadTenantFile(this.tenantId, source, file.file_id);
                this.downloadBlob(file.name, response.data);
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '附件下载失败');
            }
        },
        async waitExport(jobId) {
            for (let attempt = 0; attempt < 10; attempt += 1) {
                const response = await getAnnouncementExport(this.tenantId, jobId);
                const data = response.data.data;
                if (!data.ok) return data;
                if (data.status === 'ready' || data.status === 'failed') return data;
                await new Promise((resolve) => setTimeout(resolve, 1500));
            }
            return { ok: true, status: 'pending' };
        },
        async exportReads(row) {
            try {
                const created = await createAnnouncementExport(this.tenantId, row.id);
                const job = created.data.data;
                if (!job.ok) {
                    ElMessage.error(job.error ?? '导出任务创建失败');
                    return;
                }
                ElMessage.info('导出任务已提交，完成后会收到站内通知');
                const result = await this.waitExport(job.job_id);
                if (!result.ok || result.status === 'failed') {
                    ElMessage.error(result.error ?? '导出失败');
                    return;
                }
                if (result.status === 'pending') {
                    ElMessage.info('导出仍在生成中，完成后会在通知中提醒下载');
                    return;
                }
                const file = await downloadTenantFile(this.tenantId, 'tenant', result.file_id);
                this.downloadBlob(
                    result.file_name || `tenant-announcement-${row.id}-reads.csv`,
                    file.data,
                );
                ElMessage.success('导出完成');
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '导出失败');
            }
        },
        mailStatusLabel(status) {
            return (
                { pending: '待发送', processing: '发送中', succeeded: '已发送', dead: '失败' }[status] ??
                status
            );
        },
        mailStatusTag(status) {
            return { pending: 'warning', processing: 'primary', succeeded: 'success', dead: 'danger' }[status] ?? 'info';
        },
        async openMailStats(row) {
            this.mailStats = null;
            this.mailStatsVisible = true;
            try {
                const response = await getAnnouncementEmailStats(this.tenantId, row.id);
                this.mailStats = response.data.data;
            } catch (error) {
                this.mailStatsVisible = false;
                ElMessage.error(error.response?.data?.code ?? '邮件统计加载失败');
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
.announcement-main { min-width: 0; flex: 1; }
.announcement-title { display: flex; align-items: center; gap: 6px; font-size: 15px; font-weight: 600; color: #303133; }
.announcement-actions { display: flex; flex-direction: column; align-items: flex-end; gap: 4px; }
.dot { width: 7px; height: 7px; border-radius: 50%; background: #409eff; }
.announcement-body { margin-top: 6px; white-space: pre-wrap; font-size: 13px; line-height: 1.7; color: #606266; }
.announcement-meta { margin-top: 6px; font-size: 12px; color: #909399; }
.attachment-list { display: flex; flex-direction: column; align-items: flex-start; gap: 4px; margin-top: 6px; }
.attachment-line { display: flex; align-items: center; gap: 8px; }
.preview-image { display: block; max-width: 100%; max-height: 72vh; margin: 0 auto; }
.preview-frame { width: 100%; height: 72vh; border: 0; }
.preview-text { max-height: 72vh; overflow: auto; margin: 0; padding: 12px; background: #f5f7fa; border-radius: 6px; white-space: pre-wrap; line-height: 1.7; }
.attachment-editor { display: flex; flex-direction: column; align-items: flex-start; gap: 6px; width: 100%; }
.attachment-row { display: flex; align-items: center; gap: 8px; }
.hint { font-size: 12px; color: #909399; }
.detail-title { margin: 0 0 8px; font-size: 18px; color: #1f2d3d; }
.detail-tag { margin-bottom: 6px; }
.detail-body { margin: 8px 0 16px; line-height: 1.8; color: #303133; }
.markdown-preview { width: 100%; margin-top: 8px; padding: 10px 12px; border: 1px dashed #dcdfe6; border-radius: 6px; background: #fafafa; }
.preview-label { margin-bottom: 6px; font-size: 12px; color: #909399; }
.markdown-body { white-space: normal; line-height: 1.8; color: #303133; word-break: break-word; }
.markdown-body :deep(p) { margin: 0 0 10px; }
.markdown-body :deep(h1),
.markdown-body :deep(h2),
.markdown-body :deep(h3),
.markdown-body :deep(h4),
.markdown-body :deep(h5),
.markdown-body :deep(h6) { margin: 14px 0 8px; color: #1f2d3d; }
.markdown-body :deep(h1) { font-size: 20px; }
.markdown-body :deep(h2) { font-size: 18px; }
.markdown-body :deep(h3) { font-size: 16px; }
.markdown-body :deep(ul),
.markdown-body :deep(ol) { margin: 0 0 10px; padding-left: 22px; }
.markdown-body :deep(blockquote) { margin: 0 0 10px; padding: 6px 12px; border-left: 3px solid #dcdfe6; color: #606266; background: #f7f8fa; }
.markdown-body :deep(pre) { margin: 0 0 10px; padding: 10px 12px; overflow: auto; background: #f5f7fa; border-radius: 6px; }
.markdown-body :deep(code) { padding: 1px 4px; border-radius: 3px; background: #f0f2f5; font-family: Consolas, Monaco, monospace; font-size: 12px; }
.markdown-body :deep(pre code) { padding: 0; background: transparent; }
.markdown-body :deep(a) { color: #409eff; text-decoration: none; }
.markdown-body :deep(hr) { border: 0; border-top: 1px solid #ebeef5; margin: 12px 0; }
.full-width { width: 100%; }
</style>
