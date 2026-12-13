<template>
    <div>
        <DataTablePage
            ref="page"
            title="租户列表"
            description="查看平台下的租户；筛选、分页与数据范围均由服务端控制。"
            :items="items"
            :loading="loading"
            v-model:selected="selected"
            :total="total"
            :page="page"
            :page-size="pageSize"
            @search="search"
            @reset="reset"
            @refresh="refresh"
            @update:page="onPageChange"
            @update:pageSize="onSizeChange"
        >
            <template #toolbar>
                <el-button
                    v-permission="'platform:tenant:create'"
                    type="primary"
                    @click="openCreate"
                >
                    新建租户
                </el-button>
                <el-dropdown
                    trigger="click"
                    :disabled="selected.length === 0"
                    @command="onBatchCommand"
                >
                    <el-button :disabled="selected.length === 0">
                        批量操作 <el-icon class="el-icon--right"><AppIcon name="menu" /></el-icon>
                    </el-button>
                    <template #dropdown>
                        <el-dropdown-menu>
                            <el-dropdown-item command="suspend">暂停所选</el-dropdown-item>
                            <el-dropdown-item command="resume">恢复所选</el-dropdown-item>
                        </el-dropdown-menu>
                    </template>
                </el-dropdown>
            </template>

            <template #filters>
                <el-input
                    v-model="filters.keyword"
                    placeholder="租户编码 / 名称"
                    clearable
                    class="filter-input"
                    @input="onKeywordInput"
                    @keyup.enter="search"
                    @clear="search"
                />
                <el-select
                    v-model="filters.status"
                    placeholder="状态"
                    clearable
                    class="filter-select"
                    @change="search"
                >
                    <el-option label="待开通" value="pending" />
                    <el-option label="活跃" value="active" />
                    <el-option label="已暂停" value="suspended" />
                    <el-option label="已关闭" value="closed" />
                </el-select>
            </template>

            <template #empty>
                <div class="empty-state">
                    <div>{{ filters.keyword || filters.status ? '没有符合条件的租户' : '暂无租户' }}</div>
                    <el-button
                        v-if="filters.keyword || filters.status"
                        link
                        type="primary"
                        class="empty-action"
                        @click="reset"
                    >
                        清空筛选
                    </el-button>
                    <el-button v-else link type="primary" class="empty-action" @click="refresh">
                        重新加载
                    </el-button>
                </div>
            </template>

            <el-table-column type="selection" width="48" />
            <el-table-column prop="code" label="编码" min-width="160">
                <template #default="{ row }">
                    <el-button link type="primary" @click="openDetail(row)">{{ row.code }}</el-button>
                </template>
            </el-table-column>
            <el-table-column prop="name" label="名称" min-width="180" />
            <el-table-column label="状态" width="110">
                <template #default="{ row }">
                    <el-tag :type="statusType(row.status)" size="small">{{ statusText(row.status) }}</el-tag>
                </template>
            </el-table-column>
            <el-table-column label="创建时间" width="180">
                <template #default="{ row }">{{ formatDateTime(row.created_at) }}</template>
            </el-table-column>
            <el-table-column label="操作" fixed="right" width="280">
                <template #default="{ row }">
                    <el-button link type="primary" @click="openDetail(row)">详情</el-button>
                    <el-button
                        v-if="row.status !== 'closed'"
                        v-permission="'platform:tenant:update'"
                        link
                        type="primary"
                        @click="openEdit(row)"
                    >
                        编辑
                    </el-button>
                    <el-button
                        v-if="row.status === 'pending'"
                        v-permission="'platform:tenant:activate'"
                        link
                        type="success"
                        @click="runAction(row, 'activate')"
                    >
                        激活
                    </el-button>
                    <el-button
                        v-if="row.status === 'active'"
                        v-permission="'platform:tenant:suspend'"
                        link
                        type="warning"
                        @click="runAction(row, 'suspend')"
                    >
                        暂停
                    </el-button>
                    <el-button
                        v-if="row.status === 'suspended'"
                        v-permission="'platform:tenant:resume'"
                        link
                        type="success"
                        @click="runAction(row, 'resume')"
                    >
                        恢复
                    </el-button>
                    <el-button
                        v-if="row.status !== 'closed'"
                        v-permission="'platform:tenant:close'"
                        link
                        type="danger"
                        @click="runAction(row, 'close')"
                    >
                        关闭
                    </el-button>
                </template>
            </el-table-column>
        </DataTablePage>

        <el-drawer v-model="detailVisible" title="租户详情" size="460px">
            <el-descriptions :column="1" border v-if="current">
                <el-descriptions-item label="ID">
                    {{ current.id }}
                    <el-button link type="primary" size="small" @click="copy(current.id)">复制</el-button>
                </el-descriptions-item>
                <el-descriptions-item label="编码">
                    {{ current.code }}
                    <el-button link type="primary" size="small" @click="copy(current.code)">复制</el-button>
                </el-descriptions-item>
                <el-descriptions-item label="名称">{{ current.name }}</el-descriptions-item>
                <el-descriptions-item label="描述">{{ current.description || '-' }}</el-descriptions-item>
                <el-descriptions-item label="状态">
                    <el-tag :type="statusType(current.status)" size="small">
                        {{ statusText(current.status) }}
                    </el-tag>
                </el-descriptions-item>
                <el-descriptions-item label="时区">{{ current.timezone || '-' }}</el-descriptions-item>
                <el-descriptions-item label="语言">{{ current.locale || '-' }}</el-descriptions-item>
                <el-descriptions-item label="所有者成员">
                    {{ current.owner_name || current.owner_member_id || '-' }}
                </el-descriptions-item>
                <el-descriptions-item label="版本">{{ current.version ?? '-' }}</el-descriptions-item>
                <el-descriptions-item label="创建时间">{{ formatDateTime(current.created_at) }}</el-descriptions-item>
                <el-descriptions-item label="更新时间">{{ formatDateTime(current.updated_at) }}</el-descriptions-item>
            </el-descriptions>
        </el-drawer>

        <el-dialog
            v-model="formVisible"
            :title="formMode === 'create' ? '新建租户' : '编辑租户'"
            width="480px"
        >
            <el-form :model="form" label-width="84px">
                <el-form-item label="编码" required>
                    <el-input
                        v-model="form.code"
                        placeholder="如 tn-251212-a1b2c3d4"
                        :disabled="formMode === 'edit'"
                        class="code-input"
                    >
                        <template #append>
                            <el-button
                                v-if="formMode === 'create'"
                                :loading="codeLoading"
                                @click="generateCode"
                            >
                                生成
                            </el-button>
                        </template>
                    </el-input>
                    <div class="form-hint">格式 tn-yymmdd-8位随机码，生成时校验唯一性</div>
                </el-form-item>
                <el-form-item label="名称" required>
                    <el-input v-model="form.name" placeholder="租户名称" />
                </el-form-item>
                <el-form-item v-if="formMode === 'create'" label="初始所有者" required>
                    <el-select v-model="form.owner_user_id" filterable class="form-select" placeholder="选择全局账号">
                        <el-option
                            v-for="user in ownerCandidates"
                            :key="user.user_id"
                            :label="`${user.display_name}${user.identity ? ' (' + user.identity + ')' : ''}`"
                            :value="user.user_id"
                        />
                    </el-select>
                    <div class="form-hint">开户后由该账号作为初始所有者，可在开通审核页接受邀请</div>
                </el-form-item>
                <el-form-item v-if="formMode === 'create'" label="核心套餐" required>
                    <el-select
                        v-model="form.core_plan_version_id"
                        filterable
                        class="form-select"
                        placeholder="选择已发布的 core 套餐版本"
                        :loading="corePlanLoading"
                    >
                        <el-option
                            v-for="version in corePlanVersions"
                            :key="version.id"
                            :label="version.label"
                            :value="version.id"
                        />
                    </el-select>
                    <div class="form-hint">
                        {{ corePlanVersions.length ? '开户时自动初始化 core 订阅' : '暂无已发布 core 套餐版本，请先在套餐版本中创建并发布' }}
                    </div>
                </el-form-item>
                <el-form-item label="描述">
                    <el-input v-model="form.description" type="textarea" :rows="2" />
                </el-form-item>
                <el-form-item label="时区">
                    <el-select v-model="form.timezone" filterable class="form-select">
                        <el-option v-for="item in timezoneOptions" :key="item.code" :label="item.label" :value="item.code" />
                    </el-select>
                </el-form-item>
                <el-form-item label="语言">
                    <el-select v-model="form.locale" filterable class="form-select">
                        <el-option v-for="item in localeOptions" :key="item.code" :label="item.label" :value="item.code" />
                    </el-select>
                </el-form-item>
            </el-form>
            <template #footer>
                <el-button @click="formVisible = false">取消</el-button>
                <el-button type="primary" :loading="formLoading" @click="submitForm">确定</el-button>
            </template>
        </el-dialog>
    </div>
</template>

<script>
import { ElMessage, ElMessageBox } from 'element-plus';
import AppIcon from '@/components/AppIcon.vue';
import DataTablePage from '@/components/DataTablePage.vue';
import {
    createTenant,
    getTenant,
    listTenants,
    ownerCandidates,
    suggestTenantCode,
    tenantAction,
    updateTenant,
} from '@/api/platform.js';
import { dictionaryItems } from '@/api/system.js';
import { listPlanVersions, listPlans, listProducts } from '@/api/product.js';
import { formatDateTime } from '@/utils/format.js';
import { preferences, savePreferences } from '@/utils/preferences.js';

const statusMap = {
    pending: { text: '待开通', type: 'warning' },
    active: { text: '活跃', type: 'success' },
    suspended: { text: '已暂停', type: 'danger' },
    closed: { text: '已关闭', type: 'info' },
};

const actionLabels = {
    activate: '激活',
    suspend: '暂停',
    resume: '恢复',
    close: '关闭',
};

export default {
    name: 'TenantList',
    components: { AppIcon, DataTablePage },
    data() {
        return {
            items: [],
            selected: [],
            loading: false,
            total: 0,
            page: 1,
            pageSize: preferences.pageSize,
            filters: { keyword: '', status: '' },
            detailVisible: false,
            current: null,
            formVisible: false,
            formMode: 'create',
            formLoading: false,
            form: {
                id: null,
                code: '',
                name: '',
                owner_user_id: null,
                core_plan_version_id: '',
                description: '',
                timezone: 'UTC',
                locale: 'zh-CN',
                version: 1,
            },
            keywordTimer: null,
            codeLoading: false,
            timezoneOptions: [],
            localeOptions: [],
            ownerCandidates: [],
            corePlanVersions: [],
            corePlanLoading: false,
        };
    },
    computed: {
        allOptions() {
            return [...this.timezoneOptions, ...this.localeOptions];
        },
    },
    mounted() {
        this.load();
        this.loadOptions();
        this.loadOwners();
    },
    beforeUnmount() {
        if (this.keywordTimer) clearTimeout(this.keywordTimer);
    },
    methods: {
        formatDateTime,
        async loadOptions() {
            try {
                const [tz, locale] = await Promise.all([
                    dictionaryItems('system.timezone'),
                    dictionaryItems('system.locale'),
                ]);
                if (tz.data.data.ok) this.timezoneOptions = tz.data.data.items ?? [];
                if (locale.data.data.ok) this.localeOptions = locale.data.data.items ?? [];
            } catch {
                // 字典不可用时保留空选项，用户仍可手动输入。
            }
        },
        async loadOwners() {
            try {
                const response = await ownerCandidates();
                const result = response.data.data;
                if (result.ok) this.ownerCandidates = result.users ?? [];
            } catch {
                // 候选列表失败时用户无法提交，提示由接口错误给出
            }
        },
        async loadCorePlanVersions() {
            this.corePlanLoading = true;
            this.corePlanVersions = [];
            try {
                const productsResponse = await listProducts({ limit: 100, offset: 0, keyword: 'core' });
                const products = productsResponse.data.data.items ?? [];
                const core = products.find((product) => product.code === 'core' && product.status === 'active');
                if (!core) return;
                const plansResponse = await listPlans({
                    product_id: core.id,
                    limit: 100,
                    offset: 0,
                    status: 'active',
                });
                const plans = plansResponse.data.data.items ?? [];
                const groups = await Promise.all(
                    plans.map(async (plan) => {
                        const versionsResponse = await listPlanVersions(plan.id, { limit: 100, offset: 0 });
                        const versions = versionsResponse.data.data.items ?? [];
                        return versions
                            .filter((version) => version.status === 'published')
                            .map((version) => ({
                                id: version.id,
                                label: `${plan.name} · v${version.version_no} · ${version.currency} ${version.price_amount} · ${version.duration_days}天`,
                            }));
                    }),
                );
                this.corePlanVersions = groups.flat();
                this.form.core_plan_version_id = this.corePlanVersions[0]?.id ?? '';
            } catch {
                // 无可用 core 套餐时保持空列表，提交由后端返回明确错误。
            } finally {
                this.corePlanLoading = false;
            }
        },
        async generateCode() {
            this.codeLoading = true;
            try {
                const response = await suggestTenantCode();
                const result = response.data.data;
                if (result.ok) this.form.code = result.code;
                else ElMessage.error(result.error ?? '生成失败');
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '生成失败');
            } finally {
                this.codeLoading = false;
            }
        },
        statusText(status) {
            return statusMap[status]?.text ?? status;
        },
        statusType(status) {
            return statusMap[status]?.type ?? 'info';
        },
        async load() {
            this.loading = true;
            try {
                const response = await listTenants({
                    limit: this.pageSize,
                    offset: (this.page - 1) * this.pageSize,
                    status: this.filters.status || undefined,
                    keyword: this.filters.keyword || undefined,
                });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '列表加载失败');
                    this.items = [];
                    this.total = 0;
                    return;
                }
                this.items = result.items ?? [];
                this.total = Number(result.total ?? 0);
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '列表加载失败');
                this.items = [];
                this.total = 0;
            } finally {
                this.loading = false;
            }
        },
        search() {
            this.page = 1;
            this.load();
        },
        onKeywordInput() {
            if (this.keywordTimer) clearTimeout(this.keywordTimer);
            this.keywordTimer = setTimeout(() => this.search(), 300);
        },
        reset() {
            this.filters = { keyword: '', status: '' };
            this.selected = [];
            this.$refs.page?.clearSelection();
            this.search();
        },
        onPageChange(page) {
            this.page = page;
            this.load();
        },
        onSizeChange(pageSize) {
            this.pageSize = pageSize;
            preferences.pageSize = pageSize;
            savePreferences();
            this.page = 1;
            this.load();
        },
        refresh() {
            this.load();
        },
        async openDetail(row) {
            this.current = { ...row };
            this.detailVisible = true;
            try {
                const response = await getTenant(row.id);
                const result = response.data.data;
                if (result.ok) this.current = result.tenant;
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '详情加载失败');
            }
        },
        resetForm() {
            this.form = {
                id: null,
                code: '',
                name: '',
                owner_user_id: null,
                core_plan_version_id: '',
                description: '',
                timezone: 'UTC',
                locale: 'zh-CN',
                version: 1,
            };
        },
        async openCreate() {
            this.resetForm();
            this.formMode = 'create';
            this.formVisible = true;
            await this.loadCorePlanVersions();
        },
        openEdit(row) {
            this.form = {
                id: row.id,
                code: row.code,
                name: row.name,
                description: row.description ?? '',
                timezone: row.timezone ?? 'UTC',
                locale: row.locale ?? 'zh-CN',
                version: row.version ?? 1,
            };
            this.formMode = 'edit';
            this.formVisible = true;
        },
        async submitForm() {
            if (!this.form.code || !this.form.name) {
                ElMessage.warning('请填写编码和名称');
                return;
            }
            if (this.formMode === 'create' && !this.form.owner_user_id) {
                ElMessage.warning('请选择初始所有者');
                return;
            }
            if (this.formMode === 'create' && !this.form.core_plan_version_id) {
                ElMessage.warning('请选择已发布的 core 套餐版本');
                return;
            }
            this.formLoading = true;
            try {
                const payload = {
                    code: this.form.code,
                    name: this.form.name,
                    description: this.form.description || null,
                    timezone: this.form.timezone,
                    locale: this.form.locale,
                };
                if (this.formMode === 'create') {
                    payload.owner_user_id = this.form.owner_user_id;
                    payload.core_plan_version_id = this.form.core_plan_version_id;
                }
                const response =
                    this.formMode === 'create'
                        ? await createTenant(payload)
                        : await updateTenant(this.form.id, { ...payload, version: this.form.version });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '保存失败');
                    return;
                }
                ElMessage.success(this.formMode === 'create' ? '租户已创建' : '租户已更新');
                this.formVisible = false;
                this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '保存失败');
            } finally {
                this.formLoading = false;
            }
        },
        async runAction(row, action) {
            let reason;
            if (action === 'close') {
                try {
                    const result = await ElMessageBox.prompt(
                        '关闭租户为高风险操作，请输入关闭原因：',
                        '关闭租户',
                        {
                            confirmButtonText: '确认关闭',
                            cancelButtonText: '取消',
                            inputValidator: (value) => (value && value.trim().length >= 2 ? true : '原因至少 2 个字符'),
                        },
                    );
                    reason = result.value;
                } catch {
                    return;
                }
            } else {
                try {
                    await ElMessageBox.confirm(
                        `确定要${actionLabels[action]}租户「${row.name}」吗？`,
                        '提示',
                        { type: 'warning' },
                    );
                } catch {
                    return;
                }
            }
            try {
                const response = await tenantAction(row.id, action, {
                    version: row.version,
                    ...(reason ? { reason } : {}),
                });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '操作失败');
                    return;
                }
                ElMessage.success(`${actionLabels[action]}成功`);
                this.load();
                if (this.detailVisible && this.current?.id === row.id) {
                    this.current = result.tenant;
                }
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '操作失败');
            }
        },
        async onBatchCommand(action) {
            if (this.selected.length === 0) return;
            try {
                await ElMessageBox.confirm(
                    `确定要${actionLabels[action]}选中的 ${this.selected.length} 个租户吗？`,
                    '批量操作',
                    { type: 'warning' },
                );
            } catch {
                return;
            }
            let success = 0;
            let failed = 0;
            for (const row of this.selected) {
                try {
                    const response = await tenantAction(row.id, action, { version: row.version });
                    if (response.data.data.ok) success += 1;
                    else failed += 1;
                } catch {
                    failed += 1;
                }
            }
            ElMessage[failed ? 'warning' : 'success'](`成功 ${success} 项，失败 ${failed} 项`);
            this.selected = [];
            this.$refs.page?.clearSelection();
            this.load();
        },
        async copy(value) {
            if (!value) return;
            try {
                await navigator.clipboard.writeText(String(value));
                ElMessage.success('已复制');
            } catch {
                ElMessage.warning('复制失败');
            }
        },
    },
};
</script>

<style scoped>
.filter-input {
    width: 260px;
}
.filter-select {
    width: 140px;
}
.empty-state {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 4px;
}
.empty-action {
    margin-top: 4px;
}
.code-input {
    width: calc(100% - 70px);
}
.form-hint {
    margin-top: 4px;
    font-size: 12px;
    color: #909399;
}
.form-select {
    width: 100%;
}
</style>
