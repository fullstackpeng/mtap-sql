<template>
    <div class="grants-page">
        <div class="page-head">
            <div>
                <h2>成员授权</h2>
                <p>为租户成员分配自定义或内置角色；所有者角色由所有权流程维护，不能在此修改。</p>
            </div>
            <div class="head-actions">
                <el-button v-if="canInvite" type="primary" @click="openInvite">邀请成员</el-button>
                <el-button @click="load">刷新</el-button>
            </div>
        </div>

        <el-table :data="members" v-loading="loading" size="small">
            <el-table-column prop="display_name" label="成员" min-width="150">
                <template #default="{ row }">
                    {{ row.display_name || row.identity?.display_name || '-' }}
                </template>
            </el-table-column>
            <el-table-column label="账号" min-width="140">
                <template #default="{ row }">{{ row.identity?.username || row.user_id }}</template>
            </el-table-column>
            <el-table-column label="部门" min-width="140">
                <template #default="{ row }">{{ row.department_name || '-' }}</template>
            </el-table-column>
            <el-table-column label="状态" width="100">
                <template #default="{ row }">
                    <el-tag :type="row.status === 'active' ? 'success' : 'info'" size="small">
                        {{ row.status }}
                    </el-tag>
                </template>
            </el-table-column>
            <el-table-column label="角色" min-width="200">
                <template #default="{ row }">
                    <el-tag v-for="role in row.roles" :key="role.id" size="small" class="role-tag">
                        {{ role.name }}
                    </el-tag>
                    <span v-if="!row.roles?.length" class="muted">未分配</span>
                </template>
            </el-table-column>
            <el-table-column label="岗位" min-width="180">
                <template #default="{ row }">
                    <el-tag v-for="position in row.positions" :key="position.id" size="small" class="role-tag">
                        {{ position.name }}{{ position.is_primary ? '（主）' : '' }}
                    </el-tag>
                    <span v-if="!row.positions?.length" class="muted">未分配</span>
                </template>
            </el-table-column>
            <el-table-column label="操作" width="280" fixed="right">
                <template #default="{ row }">
                    <el-button link type="primary" @click="openDepartment(row)">调部门</el-button>
                    <el-button link type="primary" @click="openPositions(row)">岗位</el-button>
                    <el-button
                        v-if="row.id !== ownerMemberId"
                        link
                        type="primary"
                        @click="openAssign(row)"
                    >
                        分配角色
                    </el-button>
                    <el-dropdown
                        v-if="row.id !== ownerMemberId && row.status !== 'removed'"
                        trigger="click"
                        @command="(command) => onStatusCommand(row, command)"
                    >
                        <el-button link type="primary">状态</el-button>
                        <template #dropdown>
                            <el-dropdown-menu>
                                <el-dropdown-item v-if="row.status === 'active'" command="suspend">暂停</el-dropdown-item>
                                <el-dropdown-item v-if="row.status === 'suspended'" command="resume">恢复</el-dropdown-item>
                                <el-dropdown-item command="remove" divided>移除</el-dropdown-item>
                            </el-dropdown-menu>
                        </template>
                    </el-dropdown>
                    <span v-else-if="row.id === ownerMemberId" class="muted">所有者</span>
                    <span v-else class="muted">已移除</span>
                </template>
            </el-table-column>
        </el-table>

        <div class="pager">
            <el-pagination
                background
                layout="total, prev, pager, next"
                :total="total"
                :page-size="pageSize"
                :current-page="page"
                @current-change="onPage"
            />
        </div>

        <el-card v-if="canListInvitations" class="invitation-card" shadow="never">
            <template #header>
                <div class="invitation-head">
                    <div>
                        <div class="card-title">成员邀请</div>
                        <div class="muted">
                            邀请绑定已有全局账号；被邀请人登录租户端后通过邀请链接接受。
                        </div>
                    </div>
                    <el-select
                        v-model="invitationStatus"
                        size="small"
                        class="status-select"
                        placeholder="全部状态"
                        clearable
                        @change="onInvitationStatus"
                    >
                        <el-option label="待处理" value="pending" />
                        <el-option label="已接受" value="accepted" />
                        <el-option label="已撤销" value="revoked" />
                        <el-option label="已过期" value="expired" />
                    </el-select>
                </div>
            </template>

            <el-table :data="invitations" v-loading="invitationLoading" size="small">
                <el-table-column label="被邀请人" min-width="150">
                    <template #default="{ row }">
                        {{ row.target_display_name || '-' }}
                        <span class="muted">（{{ row.target_username || row.target_user_id }}）</span>
                    </template>
                </el-table-column>
                <el-table-column label="部门" min-width="120">
                    <template #default="{ row }">{{ row.department_name || '-' }}</template>
                </el-table-column>
                <el-table-column label="状态" width="100">
                    <template #default="{ row }">
                        <el-tag :type="invitationTag(row.status)" size="small">
                            {{ invitationLabel(row.status) }}
                        </el-tag>
                    </template>
                </el-table-column>
                <el-table-column label="过期时间" min-width="160">
                    <template #default="{ row }">{{ formatDateTime(row.expires_at) || '-' }}</template>
                </el-table-column>
                <el-table-column label="操作" width="150">
                    <template #default="{ row }">
                        <template v-if="row.status === 'pending'">
                            <el-button
                                v-if="canInvite"
                                link
                                type="primary"
                                @click="resendRow(row)"
                            >
                                重发
                            </el-button>
                            <el-button
                                v-if="canRevokeInvitation"
                                link
                                type="danger"
                                @click="revokeRow(row)"
                            >
                                撤销
                            </el-button>
                        </template>
                        <span v-else class="muted">-</span>
                    </template>
                </el-table-column>
            </el-table>

            <div class="pager">
                <el-pagination
                    background
                    layout="total, prev, pager, next"
                    :total="invitationTotal"
                    :page-size="invitationPageSize"
                    :current-page="invitationPage"
                    @current-change="onInvitationPage"
                />
            </div>
        </el-card>

        <el-dialog v-model="inviteVisible" title="邀请成员" width="540px">
            <el-form :model="inviteForm" label-width="90px">
                <el-form-item label="账号" required>
                    <el-input
                        v-model="inviteForm.target_username"
                        placeholder="已有全局账号的用户名或已验证邮箱"
                    />
                </el-form-item>
                <el-form-item label="邮箱">
                    <el-input
                        v-model="inviteForm.target_email"
                        placeholder="用于发送邀请邮件，已有账号可留空使用账号已验证邮箱"
                    />
                    <div class="form-hint">
                        新账号建议填写邮箱；邮件链接用于激活账号和接受邀请。
                    </div>
                </el-form-item>
                <el-form-item label="部门">
                    <el-tree-select
                        v-model="inviteForm.department_id"
                        :data="departmentTree"
                        :props="{ label: 'name', children: 'children' }"
                        node-key="id"
                        check-strictly
                        clearable
                        class="form-select"
                    />
                </el-form-item>
                <el-form-item v-if="canOnboard" label="待激活账号">
                    <el-checkbox v-model="inviteForm.allow_onboarding">
                        账号不存在时创建待激活全局账号
                    </el-checkbox>
                    <div class="form-hint">
                        被邀请人需要通过邀请链接设置密码后才能登录；暂不发送邮件。
                    </div>
                </el-form-item>
            </el-form>
            <template #footer>
                <el-button @click="inviteVisible = false">取消</el-button>
                <el-button type="primary" :loading="inviteSaving" @click="submitInvite">
                    签发邀请
                </el-button>
            </template>
        </el-dialog>

        <el-dialog v-model="inviteResultVisible" title="邀请已创建" width="620px">
            <el-alert
                v-if="inviteResult?.email_sent"
                type="success"
                :closable="false"
                show-icon
                :title="`邀请邮件已发送至 ${inviteResult.target_email}`"
                class="invite-result-hint"
            />
            <el-alert
                v-else-if="inviteResult?.email_queued"
                type="success"
                :closable="false"
                show-icon
                :title="`邀请邮件已加入发送队列（${inviteResult.target_email || '收件邮箱'}）。`"
                class="invite-result-hint"
            />
            <el-alert
                v-else
                type="warning"
                :closable="false"
                show-icon
                :title="`邀请邮件未发送（${inviteResult?.email_reason || 'NO_TARGET_EMAIL'}），请复制链接手动发送。`"
                class="invite-result-hint"
            />
            <el-alert
                v-if="inviteResult?.account_pending"
                type="warning"
                :closable="false"
                show-icon
                title="该账号尚未激活，被邀请人打开链接后需要先设置密码。"
                class="invite-result-hint"
            />
            <p class="invite-target">
                被邀请人：{{ inviteResult?.target_display_name }}
                （{{ inviteResult?.target_identity }}）
            </p>
            <el-input :model-value="inviteLink" readonly>
                <template #append>
                    <el-button @click="copyInviteLink">复制</el-button>
                </template>
            </el-input>
            <template #footer>
                <el-button type="primary" @click="inviteResultVisible = false">完成</el-button>
            </template>
        </el-dialog>

        <el-dialog v-model="assignVisible" :title="`分配角色 · ${target?.display_name ?? ''}`" width="520px">
            <el-checkbox-group v-model="selectedRoleIds">
                <div v-for="role in assignableRoles" :key="role.id" class="role-option">
                    <el-checkbox :value="role.id">
                        {{ role.name }}
                        <span class="role-code">{{ role.code }}</span>
                    </el-checkbox>
                </div>
            </el-checkbox-group>
            <template #footer>
                <el-button @click="assignVisible = false">取消</el-button>
                <el-button type="primary" :loading="saving" @click="saveRoles">保存</el-button>
            </template>
        </el-dialog>

        <el-dialog v-model="positionVisible" :title="`分配岗位 · ${positionTarget?.display_name ?? ''}`" width="560px">
            <el-table :data="positions" size="small" max-height="360">
                <el-table-column label="选择" width="70">
                    <template #default="{ row }">
                        <el-checkbox
                            :model-value="selectedPositionIds.includes(row.id)"
                            @change="(checked) => togglePosition(row.id, checked)"
                        />
                    </template>
                </el-table-column>
                <el-table-column prop="name" label="岗位" min-width="140" />
                <el-table-column prop="code" label="编码" min-width="150" />
                <el-table-column label="主岗位" width="90">
                    <template #default="{ row }">
                        <el-radio
                            :model-value="primaryPositionId"
                            :value="row.id"
                            :disabled="!selectedPositionIds.includes(row.id)"
                            @change="primaryPositionId = row.id"
                        >
                            主
                        </el-radio>
                    </template>
                </el-table-column>
            </el-table>
            <template #footer>
                <el-button @click="positionVisible = false">取消</el-button>
                <el-button type="primary" :loading="saving" @click="savePositions">保存</el-button>
            </template>
        </el-dialog>

        <el-dialog v-model="departmentVisible" :title="`调整部门 · ${departmentTarget?.display_name ?? ''}`" width="500px">
            <el-form :model="departmentForm" label-width="90px">
                <el-form-item label="目标部门" required>
                    <el-tree-select
                        v-model="departmentForm.department_id"
                        :data="departmentTree"
                        :props="{ label: 'name', children: 'children' }"
                        node-key="id"
                        check-strictly
                        class="form-select"
                    />
                </el-form-item>
            </el-form>
            <template #footer>
                <el-button @click="departmentVisible = false">取消</el-button>
                <el-button type="primary" :loading="saving" @click="saveDepartment">保存</el-button>
            </template>
        </el-dialog>
    </div>
</template>

<script>
import { ElMessage, ElMessageBox } from 'element-plus';
import {
    createInvitation,
    listInvitations,
    resendInvitation,
    revokeInvitation,
} from '@/api/tenant';
import { useAuthStore } from '@/stores/auth.js';
import { formatDateTime } from '@/utils/format.js';
import { preferences } from '@/utils/preferences.js';
import {
    listDepartments,
    listMemberPositions,
    listMemberRoles,
    listMembers,
    listPositions,
    listRoles,
    memberStatusAction,
    replaceMemberRoles,
    setMemberPositions,
    updateMemberDepartment,
} from '@/api/rbac.js';

export default {
    name: 'TenantMemberGrants',
    data() {
        return {
            auth: useAuthStore(),
            members: [],
            roles: [],
            positions: [],
            ownerMemberId: null,
            total: 0,
            page: 1,
            pageSize: preferences.pageSize,
            loading: false,
            saving: false,
            assignVisible: false,
            target: null,
            selectedRoleIds: [],
            departmentTree: [],
            departmentVisible: false,
            departmentTarget: null,
            departmentForm: { department_id: '', version: 1 },
            positionVisible: false,
            positionTarget: null,
            selectedPositionIds: [],
            primaryPositionId: '',
            invitations: [],
            invitationTotal: 0,
            invitationPage: 1,
            invitationPageSize: preferences.pageSize,
            invitationStatus: '',
            invitationLoading: false,
            inviteVisible: false,
            inviteSaving: false,
            inviteForm: { target_username: '', target_email: '', department_id: '', allow_onboarding: false },
            inviteResultVisible: false,
            inviteResult: null,
        };
    },
    computed: {
        assignableRoles() {
            return this.roles.filter((role) => role.code !== 'tenant_owner' && role.is_enabled);
        },
        canInvite() {
            return this.auth.permissions.includes('tenant:invitation:create');
        },
        canListInvitations() {
            return this.auth.permissions.includes('tenant:invitation:list');
        },
        canRevokeInvitation() {
            return this.auth.permissions.includes('tenant:invitation:revoke');
        },
        canOnboard() {
            return this.auth.permissions.includes('tenant:invitation:onboard');
        },
        inviteLink() {
            if (!this.inviteResult?.token) return '';
            const path = this.inviteResult.account_pending ? '/onboarding?token=' : '/login?invite=';
            return `${window.location.origin}${path}${encodeURIComponent(this.inviteResult.token)}`;
        },
    },
    mounted() {
        this.load();
    },
    methods: {
        formatDateTime,
        tenantId() {
            return this.auth.currentTenant?.tenant_id ?? this.auth.tenants?.[0]?.id ?? null;
        },
        onPage(page) {
            this.page = page;
            this.load();
        },
        buildTree(items) {
            const map = new Map(items.map((item) => [item.id, { ...item, children: [] }]));
            const roots = [];
            for (const item of map.values()) {
                if (item.parent_id && map.has(item.parent_id)) {
                    map.get(item.parent_id).children.push(item);
                } else {
                    roots.push(item);
                }
            }
            const sort = (nodes) => {
                nodes.sort((a, b) => a.sort_order - b.sort_order || Number(a.id) - Number(b.id));
                for (const node of nodes) sort(node.children);
            };
            sort(roots);
            return roots;
        },
        async load() {
            const tenantId = this.tenantId();
            if (!tenantId) {
                ElMessage.warning('尚未选择租户');
                return;
            }
            this.loading = true;
            try {
                const [membersResponse, rolesResponse, departmentsResponse, positionsResponse] =
                    await Promise.all([
                        listMembers(tenantId, {
                            limit: this.pageSize,
                            offset: (this.page - 1) * this.pageSize,
                        }),
                        listRoles(tenantId, { limit: 100, offset: 0 }),
                        listDepartments(tenantId),
                        listPositions(tenantId),
                    ]);
                const membersResult = membersResponse.data.data;
                const rolesResult = rolesResponse.data.data;
                const departmentsResult = departmentsResponse.data.data;
                const positionsResult = positionsResponse.data.data;
                if (!membersResult.ok) {
                    ElMessage.error(membersResult.error ?? '成员加载失败');
                    return;
                }
                this.roles = rolesResult.items ?? [];
                this.positions = positionsResult.items ?? [];
                this.departmentTree = this.buildTree(departmentsResult.items ?? []);
                this.total = Number(membersResult.total ?? 0);
                this.ownerMemberId = this.auth.currentTenant?.member_id ?? null;
                const members = membersResult.items ?? [];
                await Promise.all(
                    members.map(async (member) => {
                        const [roleDetail, positionDetail] = await Promise.all([
                            listMemberRoles(tenantId, member.id),
                            listMemberPositions(tenantId, member.id),
                        ]);
                        member.roles = roleDetail.data.data.ok ? roleDetail.data.data.roles : [];
                        member.positions = positionDetail.data.data.ok
                            ? positionDetail.data.data.positions
                            : [];
                    }),
                );
                this.members = members;
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '成员加载失败');
            } finally {
                this.loading = false;
            }
            await this.loadInvitations();
        },
        async loadInvitations() {
            if (!this.canListInvitations) return;
            const tenantId = this.tenantId();
            if (!tenantId) return;
            this.invitationLoading = true;
            try {
                const response = await listInvitations(tenantId, {
                    limit: this.invitationPageSize,
                    offset: (this.invitationPage - 1) * this.invitationPageSize,
                    status: this.invitationStatus || undefined,
                });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '邀请加载失败');
                    return;
                }
                this.invitations = result.items ?? [];
                this.invitationTotal = Number(result.total ?? 0);
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '邀请加载失败');
            } finally {
                this.invitationLoading = false;
            }
        },
        onInvitationPage(page) {
            this.invitationPage = page;
            this.loadInvitations();
        },
        onInvitationStatus() {
            this.invitationPage = 1;
            this.loadInvitations();
        },
        openInvite() {
            this.inviteForm = {
                target_username: '',
                target_email: '',
                department_id: '',
                allow_onboarding: false,
            };
            this.inviteVisible = true;
        },
        async submitInvite() {
            if (!this.inviteForm.target_username.trim()) {
                ElMessage.warning('请输入被邀请账号');
                return;
            }
            this.inviteSaving = true;
            try {
                const response = await createInvitation(this.tenantId(), {
                    target_username: this.inviteForm.target_username.trim(),
                    target_email: this.inviteForm.target_email.trim() || null,
                    department_id: this.inviteForm.department_id || null,
                    allow_onboarding: this.inviteForm.allow_onboarding === true,
                });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '邀请签发失败');
                    return;
                }
                this.inviteResult = result;
                this.inviteVisible = false;
                this.inviteResultVisible = true;
                await this.loadInvitations();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '邀请签发失败');
            } finally {
                this.inviteSaving = false;
            }
        },
        async resendRow(row) {
            try {
                const response = await resendInvitation(this.tenantId(), row.id);
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '重发失败');
                    return;
                }
                this.inviteResult = result;
                this.inviteResultVisible = true;
                await this.loadInvitations();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '重发失败');
            }
        },
        async revokeRow(row) {
            try {
                await ElMessageBox.confirm(
                    `确定撤销对「${row.target_display_name || row.target_username}」的邀请吗？`,
                    '提示',
                    { type: 'warning' },
                );
            } catch {
                return;
            }
            try {
                const response = await revokeInvitation(this.tenantId(), row.id);
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '撤销失败');
                    return;
                }
                ElMessage.success('邀请已撤销');
                await this.loadInvitations();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '撤销失败');
            }
        },
        async copyInviteLink() {
            try {
                await navigator.clipboard.writeText(this.inviteLink);
                ElMessage.success('邀请链接已复制');
            } catch {
                ElMessage.warning('浏览器未允许自动复制，请手动选择链接');
            }
        },
        invitationLabel(status) {
            return {
                pending: '待处理',
                accepted: '已接受',
                revoked: '已撤销',
                expired: '已过期',
            }[status] ?? status;
        },
        invitationTag(status) {
            return {
                pending: 'warning',
                accepted: 'success',
                revoked: 'info',
                expired: 'danger',
            }[status] ?? 'info';
        },
        openAssign(member) {
            this.target = member;
            this.selectedRoleIds = (member.roles ?? []).map((role) => role.id);
            this.assignVisible = true;
        },
        async saveRoles() {
            const tenantId = this.tenantId();
            this.saving = true;
            try {
                const response = await replaceMemberRoles(tenantId, this.target.id, {
                    role_ids: this.selectedRoleIds,
                    version: this.target.version,
                });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '保存失败');
                    return;
                }
                ElMessage.success('角色已更新');
                this.assignVisible = false;
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '保存失败');
            } finally {
                this.saving = false;
            }
        },
        async onStatusCommand(member, action) {
            const labels = { suspend: '暂停', resume: '恢复', remove: '移除' };
            try {
                await ElMessageBox.confirm(
                    `确定${labels[action]}成员「${member.display_name}」吗？`,
                    '提示',
                    { type: 'warning' },
                );
            } catch {
                return;
            }
            try {
                const response = await memberStatusAction(
                    this.tenantId(),
                    member.id,
                    action,
                    { version: member.version },
                );
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '操作失败');
                    return;
                }
                ElMessage.success(`已${labels[action]}`);
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '操作失败');
            }
        },
        openPositions(member) {
            this.positionTarget = member;
            this.selectedPositionIds = (member.positions ?? []).map((position) => position.id);
            this.primaryPositionId =
                (member.positions ?? []).find((position) => position.is_primary)?.id ?? '';
            this.positionVisible = true;
        },
        togglePosition(positionId, checked) {
            if (checked) {
                if (!this.selectedPositionIds.includes(positionId)) {
                    this.selectedPositionIds.push(positionId);
                }
            } else {
                this.selectedPositionIds = this.selectedPositionIds.filter((id) => id !== positionId);
                if (this.primaryPositionId === positionId) {
                    this.primaryPositionId = '';
                }
            }
        },
        async savePositions() {
            this.saving = true;
            try {
                const positions = this.selectedPositionIds.map((positionId) => ({
                    position_id: positionId,
                    is_primary: positionId === this.primaryPositionId,
                }));
                const response = await setMemberPositions(
                    this.tenantId(),
                    this.positionTarget.id,
                    { positions, version: this.positionTarget.version },
                );
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '保存失败');
                    return;
                }
                ElMessage.success('岗位已更新');
                this.positionVisible = false;
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '保存失败');
            } finally {
                this.saving = false;
            }
        },
        openDepartment(member) {
            this.departmentTarget = member;
            this.departmentForm = {
                department_id: member.department_id ?? '',
                version: member.version,
            };
            this.departmentVisible = true;
        },
        async saveDepartment() {
            if (!this.departmentForm.department_id) {
                ElMessage.warning('请选择目标部门');
                return;
            }
            this.saving = true;
            try {
                const response = await updateMemberDepartment(
                    this.tenantId(),
                    this.departmentTarget.id,
                    this.departmentForm,
                );
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '保存失败');
                    return;
                }
                ElMessage.success('成员部门已更新');
                this.departmentVisible = false;
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '保存失败');
            } finally {
                this.saving = false;
            }
        },
    },
};
</script>

<style scoped>
.grants-page {
    display: flex;
    flex-direction: column;
    gap: 16px;
}
.page-head {
    display: flex;
    align-items: flex-start;
    justify-content: space-between;
}
.page-head h2 {
    margin: 0;
    font-size: 20px;
    color: #1f2d3d;
}
.page-head p {
    margin: 6px 0 0;
    font-size: 13px;
    color: #909399;
}
.role-tag {
    margin-right: 6px;
    margin-bottom: 4px;
}
.role-option {
    padding: 6px 0;
}
.role-code {
    margin-left: 8px;
    font-size: 12px;
    color: #909399;
}
.muted {
    color: #909399;
}
.pager {
    display: flex;
    justify-content: flex-end;
}
.form-select {
    width: 100%;
}
.form-hint {
    margin-top: 4px;
    font-size: 12px;
    color: #909399;
}
.head-actions {
    display: flex;
    gap: 8px;
}
.invitation-card {
    margin-top: 8px;
}
.invitation-head {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 16px;
}
.card-title {
    font-size: 14px;
    font-weight: 600;
    color: #303133;
}
.invitation-head .muted {
    margin-top: 4px;
    font-size: 12px;
}
.status-select {
    width: 130px;
}
.invite-result-hint {
    margin-bottom: 14px;
}
.invite-target {
    margin: 0 0 10px;
    font-size: 13px;
    color: var(--app-text-secondary, #606266);
}
</style>
