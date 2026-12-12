<template>
    <div>
        <el-card>
            <template #header>
                <div class="card-header">
                    <span>邀请管理</span>
                    <div>
                        <el-button size="small" @click="load">刷新</el-button>
                        <el-button
                            v-permission="'platform:member:invite'"
                            type="primary"
                            size="small"
                            @click="dialogVisible = true"
                        >
                            邀请成员
                        </el-button>
                    </div>
                </div>
            </template>
            <el-alert
                class="notice"
                type="info"
                :closable="false"
                show-icon
                title="邀请令牌原文需通过已验证邮箱送达；本页只管理邀请状态，不展示令牌。"
            />
            <el-table :data="items" v-loading="loading" row-key="id">
                <el-table-column prop="id" label="ID" width="90" />
                <el-table-column prop="target_name" label="目标账号" min-width="160" />
                <el-table-column prop="target_user_id" label="用户 ID" width="100" />
                <el-table-column label="状态" width="100">
                    <template #default="{ row }">
                        <el-tag :type="statusType(row.status)" size="small">{{ statusText(row.status) }}</el-tag>
                    </template>
                </el-table-column>
                <el-table-column label="创建时间" width="170">
                    <template #default="{ row }">{{ formatDateTime(row.created_at) }}</template>
                </el-table-column>
                <el-table-column label="过期时间" width="170">
                    <template #default="{ row }">{{ formatDateTime(row.expires_at) }}</template>
                </el-table-column>
                <el-table-column label="操作" width="160" fixed="right">
                    <template #default="{ row }">
                        <el-button
                            v-if="row.status === 'pending'"
                            v-permission="'platform:member:invite'"
                            link
                            type="success"
                            @click="onAccept(row)"
                        >
                            接受
                        </el-button>
                        <el-button
                            v-if="row.status === 'pending'"
                            v-permission="'platform:member:invite'"
                            link
                            type="danger"
                            @click="onRevoke(row)"
                        >
                            撤销
                        </el-button>
                    </template>
                </el-table-column>
                <template #empty>
                    <div class="empty-state">暂无邀请</div>
                </template>
            </el-table>
                    <div class="list-footer">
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

        <el-dialog v-model="dialogVisible" title="邀请平台成员" width="420px" @open="loadCandidates">
            <el-form :model="form" label-width="90px">
                <el-form-item label="目标账号" required>
                    <el-select
                        v-model="form.target_user_id"
                        filterable
                        class="form-select"
                        placeholder="选择尚未加入平台的账号"
                    >
                        <el-option
                            v-for="user in candidates"
                            :key="user.user_id"
                            :label="`${user.display_name} (${user.username ?? user.user_id})`"
                            :value="user.user_id"
                        />
                    </el-select>
                    <div class="form-hint">仅显示已激活且尚未成为平台成员的全局账号</div>
                </el-form-item>
                <el-form-item label="新账号">
                    <el-button size="small" @click="accountDialog = true">新建全局账号</el-button>
                    <div class="form-hint">没有合适账号时，可先创建全局账号再回来邀请</div>
                </el-form-item>
            </el-form>
            <template #footer>
                <el-button @click="dialogVisible = false">取消</el-button>
                <el-button type="primary" :loading="saving" @click="onInvite">发送邀请</el-button>
            </template>
        </el-dialog>

        <el-dialog v-model="accountDialog" title="新建全局账号" width="420px">
            <el-form :model="account" label-width="90px">
                <el-form-item label="显示名" required>
                    <el-input v-model="account.display_name" placeholder="用户显示名" />
                </el-form-item>
                <el-form-item label="用户名" required>
                    <el-input v-model="account.username" placeholder="登录用户名" />
                </el-form-item>
                <el-form-item label="初始密码" required>
                    <el-input v-model="account.password" type="password" show-password placeholder="至少 8 位" />
                </el-form-item>
            </el-form>
            <template #footer>
                <el-button @click="accountDialog = false">取消</el-button>
                <el-button type="primary" :loading="saving" @click="onCreateAccount">创建账号</el-button>
            </template>
        </el-dialog>
    </div>
</template>

<script>
import { ElMessage, ElMessageBox } from 'element-plus';
import {
    acceptInvitation,
    createAccount,
    inviteMember,
    listInvitations,
    memberCandidates,
    revokeInvitation,
} from '@/api/rbac.js';
import { formatDateTime } from '@/utils/format.js';

const statusMap = {
    pending: { text: '待接受', type: 'warning' },
    accepted: { text: '已接受', type: 'success' },
    revoked: { text: '已撤销', type: 'info' },
    expired: { text: '已过期', type: 'info' },
};

export default {
    name: 'InvitationList',
    data() {
        return {
            items: [],
            loading: false,
            page: 1,
            limit: 20,
            total: 0,
            dialogVisible: false,
            accountDialog: false,
            saving: false,
            candidates: [],
            form: { target_user_id: '' },
            account: { display_name: '', username: '', password: '' },
        };
    },
    mounted() {
        this.load();
    },
    watch: {
        page() { this.load(); },
    },
    methods: {
        formatDateTime,
        onPage(page) { this.page = page; },
        async load() {
            this.loading = true;
            try {
                const response = await listInvitations({ limit: this.limit, offset: (this.page - 1) * this.limit });
                const result = response.data.data;
                if (result.ok) { this.items = result.items ?? []; this.total = Number(result.total ?? 0); }
                else ElMessage.error(result.error ?? '加载失败');
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '加载失败');
            } finally {
                this.loading = false;
            }
        },
        async loadCandidates() {
            try {
                const response = await memberCandidates();
                const result = response.data.data;
                if (result.ok) this.candidates = result.users ?? [];
                else ElMessage.error(result.error ?? '候选账号加载失败');
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '候选账号加载失败');
            }
        },
        async onAccept(row) {
            try {
                await ElMessageBox.confirm(
                    `确认接受发给「${row.target_name}」的邀请吗？接受后该账号将成为平台成员。`,
                    '邀请管理',
                    { type: 'warning' },
                );
            } catch {
                return;
            }
            try {
                const response = await acceptInvitation(row.id);
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '接受失败');
                    return;
                }
                ElMessage.success('邀请已接受，平台成员已创建');
                this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '接受失败');
            }
        },
        async onCreateAccount() {
            if (!this.account.display_name || !this.account.username || this.account.password.length < 8) {
                ElMessage.warning('请填写显示名、用户名和至少 8 位密码');
                return;
            }
            this.saving = true;
            try {
                const response = await createAccount(this.account);
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '创建失败');
                    return;
                }
                ElMessage.success('全局账号已创建');
                this.accountDialog = false;
                this.account = { display_name: '', username: '', password: '' };
                this.form.target_user_id = result.user.user_id;
                await this.loadCandidates();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '创建失败');
            } finally {
                this.saving = false;
            }
        },
        statusText(status) {
            return statusMap[status]?.text ?? status;
        },
        statusType(status) {
            return statusMap[status]?.type ?? 'info';
        },
        async onRevoke(row) {
            try {
                await ElMessageBox.confirm(`确定撤销发给「${row.target_name}」的邀请吗？`, '提示', { type: 'warning' });
            } catch {
                return;
            }
            try {
                const response = await revokeInvitation(row.id);
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '撤销失败');
                    return;
                }
                ElMessage.success('已撤销');
                this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '撤销失败');
            }
        },
        async onInvite() {
            if (!this.form.target_user_id || !/^\d+$/.test(this.form.target_user_id)) {
                ElMessage.warning('请输入有效的用户 ID');
                return;
            }
            this.saving = true;
            try {
                const response = await inviteMember(this.form.target_user_id);
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '邀请失败');
                    return;
                }
                ElMessage.success('邀请已创建');
                this.dialogVisible = false;
                this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '邀请失败');
            } finally {
                this.saving = false;
            }
        },
    },
};
</script>

<style scoped>
.card-header {
    display: flex;
    align-items: center;
    justify-content: space-between;
    font-weight: 600;
}
.notice {
    margin-bottom: 16px;
}
.empty-state {
    padding: 40px 0;
    color: #a8abb2;
    text-align: center;
}
.form-select {
    width: 100%;
}
.form-hint {
    margin-top: 4px;
    font-size: 12px;
    color: #909399;
}
.list-footer {
    display: flex;
    justify-content: flex-end;
    margin-top: 12px;
}
</style>
