<template>
    <div class="onboarding-page">
        <div class="page-head">
            <div>
                <h2 class="page-title">开通审核</h2>
                <p class="page-description">
                    待开通租户需满足有效所有者、根部门与初始邀请已接受，方可激活。
                </p>
            </div>
            <el-button :loading="loading" @click="load">刷新</el-button>
        </div>

        <el-card>
            <el-table :data="items" v-loading="loading" row-key="id">
                <el-table-column prop="code" label="编码" min-width="150" />
                <el-table-column prop="name" label="名称" min-width="170" />
                <el-table-column label="所有者" min-width="140">
                    <template #default="{ row }">
                        {{ row.owner_name || row.owner_member_id || '-' }}
                    </template>
                </el-table-column>
                <el-table-column label="创建时间" width="170">
                    <template #default="{ row }">{{ formatDateTime(row.created_at) }}</template>
                </el-table-column>
                <el-table-column label="激活条件" min-width="260">
                    <template #default="{ row }">
                        <div class="checks">
                            <el-tag :type="checkType(row, 'owner')" size="small">所有者</el-tag>
                            <el-tag :type="checkType(row, 'root_department')" size="small">根部门</el-tag>
                            <el-tag :type="checkType(row, 'initial_invitation')" size="small">初始邀请</el-tag>
                            <el-tag :type="checkType(row, 'core_subscription')" size="small">核心订阅</el-tag>
                        </div>
                    </template>
                </el-table-column>
                <el-table-column label="操作" width="200" fixed="right">
                    <template #default="{ row }">
                        <el-button
                            v-if="!invitationAccepted(row)"
                            v-permission="'platform:tenant:activate'"
                            link
                            type="primary"
                            @click="onAccept(row)"
                        >
                            接受邀请
                        </el-button>
                        <el-button
                            v-permission="'platform:tenant:activate'"
                            link
                            type="primary"
                            :disabled="!isReady(row)"
                            @click="onActivate(row)"
                        >
                            激活
                        </el-button>
                    </template>
                </el-table-column>
                <template #empty>
                    <div class="empty-state">暂无待开通租户</div>
                </template>
            </el-table>
            <div class="footer">
                <el-pagination
                    background
                    layout="total, prev, pager, next"
                    :total="Number(total)"
                    :page-size="limit"
                    :current-page="page"
                    @current-change="onPage"
                />
            </div>
        </el-card>
    </div>
</template>

<script>
import { ElMessage, ElMessageBox } from 'element-plus';
import { acceptInitialInvitation, listTenants, tenantAction, tenantActivationCheck } from '@/api/platform.js';
import { formatDateTime } from '@/utils/format.js';

export default {
    name: 'TenantOnboarding',
    data() {
        return {
            items: [],
            loading: false,
            page: 1,
            limit: 20,
            total: 0,
        };
    },
    mounted() {
        this.load();
    },
    watch: {
        page() {
            this.load();
        },
    },
    methods: {
        formatDateTime,
        onPage(page) {
            this.page = page;
        },
        async load() {
            this.loading = true;
            try {
                const response = await listTenants({
                    status: 'pending',
                    limit: this.limit,
                    offset: (this.page - 1) * this.limit,
                });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '加载失败');
                    return;
                }
                const items = result.items ?? [];
                this.total = Number(result.total ?? 0);
                this.items = items.map((item) => ({ ...item, checks: null }));
                await Promise.all(this.items.map((item) => this.loadCheck(item)));
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '加载失败');
            } finally {
                this.loading = false;
            }
        },
        async loadCheck(item) {
            try {
                const response = await tenantActivationCheck(item.id);
                const result = response.data.data;
                if (result.ok) {
                    item.checks = result.checks;
                    item.ready = result.ready;
                    item.owner_name = result.owner_name;
                }
            } catch {
                // 单项校验失败不阻断整页展示
            }
        },
        checkType(row, key) {
            if (row.checks === null) return 'info';
            return row.checks?.[key] ? 'success' : 'danger';
        },
        invitationAccepted(row) {
            return row.checks !== null && row.checks.initial_invitation === true;
        },
        async onAccept(row) {
            try {
                await ElMessageBox.confirm(
                    `确认由平台接受「${row.name}」的初始所有者邀请吗？接受后该账号将成为租户所有者。`,
                    '开通审核',
                    { type: 'warning' },
                );
            } catch {
                return;
            }
            try {
                const response = await acceptInitialInvitation(row.id);
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '接受失败');
                    return;
                }
                ElMessage.success('初始所有者邀请已接受');
                this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '接受失败');
            }
        },
        isReady(row) {
            return row.checks !== null && row.ready === true;
        },
        async onActivate(row) {
            try {
                await ElMessageBox.confirm(`确定激活租户「${row.name}」吗？`, '开通审核', { type: 'warning' });
            } catch {
                return;
            }
            try {
                const response = await tenantAction(row.id, 'activate', { version: row.version });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '激活失败');
                    return;
                }
                ElMessage.success('租户已激活');
                this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '激活失败');
            }
        },
    },
};
</script>

<style scoped>
.page-head {
    display: flex;
    align-items: flex-start;
    justify-content: space-between;
    margin-bottom: 16px;
}
.page-title {
    margin: 0;
    font-size: 20px;
}
.page-description {
    margin: 6px 0 0;
    font-size: 13px;
    color: #909399;
}
.checks {
    display: flex;
    gap: 6px;
    flex-wrap: wrap;
}
.footer {
    margin-top: 12px;
    font-size: 12px;
    color: #909399;
    text-align: right;
}
.empty-state {
    padding: 40px 0;
    color: #a8abb2;
    text-align: center;
}
</style>
