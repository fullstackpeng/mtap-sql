<template>
    <div class="dictionaries-page">
        <el-card>
            <template #header>
                <div class="card-header">
                    <span>数据字典</span>
                    <el-button size="small" @click="load">刷新</el-button>
                </div>
            </template>
            <el-alert
                class="notice"
                type="info"
                :closable="false"
                show-icon
                title="字典项用于租户表单的下拉选项；停用而非删除，可保留历史引用。"
            />
            <div class="dict-grid">
                <section v-for="dict in dictionaries" :key="dict.id" class="dict-section">
                    <div class="dict-head">
                        <div>
                            <h3>{{ dict.name }}</h3>
                            <span class="dict-code">{{ dict.code }}</span>
                        </div>
                        <el-button
                            v-permission="'platform:dictionary:update'"
                            type="primary"
                            size="small"
                            @click="openCreate(dict)"
                        >
                            新增
                        </el-button>
                    </div>
                    <el-table :data="dict.items" size="small" v-loading="loading">
                        <el-table-column prop="label" label="名称" min-width="140" />
                        <el-table-column prop="code" label="编码" min-width="130" />
                        <el-table-column prop="sort_order" label="排序" width="70" />
                        <el-table-column label="状态" width="90">
                            <template #default="{ row }">
                                <el-tag :type="row.is_enabled ? 'success' : 'info'" size="small">
                                    {{ row.is_enabled ? '启用' : '停用' }}
                                </el-tag>
                            </template>
                        </el-table-column>
                        <el-table-column label="操作" width="160" fixed="right">
                            <template #default="{ row }">
                                <el-button
                                    v-permission="'platform:dictionary:update'"
                                    link
                                    type="primary"
                                    @click="openEdit(row)"
                                >
                                    编辑
                                </el-button>
                                <el-button
                                    v-if="row.is_enabled"
                                    v-permission="'platform:dictionary:update'"
                                    link
                                    type="danger"
                                    @click="onDelete(row)"
                                >
                                    停用
                                </el-button>
                            </template>
                        </el-table-column>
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

                </section>
            </div>
        </el-card>

        <el-dialog v-model="formVisible" :title="formMode === 'create' ? '新增字典项' : '编辑字典项'" width="460px">
            <el-form :model="form" label-width="72px">
                <el-form-item label="编码" required>
                    <el-input v-model="form.code" :disabled="formMode === 'edit'" placeholder="如 Asia/Shanghai" />
                </el-form-item>
                <el-form-item label="名称" required>
                    <el-input v-model="form.label" placeholder="显示名称" />
                </el-form-item>
                <el-form-item label="描述">
                    <el-input v-model="form.description" type="textarea" :rows="2" />
                </el-form-item>
                <el-form-item label="排序">
                    <el-input-number v-model="form.sort_order" :min="0" />
                </el-form-item>
                <el-form-item v-if="formMode === 'edit'" label="状态">
                    <el-switch v-model="form.is_enabled" active-text="启用" inactive-text="停用" />
                </el-form-item>
            </el-form>
            <template #footer>
                <el-button @click="formVisible = false">取消</el-button>
                <el-button type="primary" :loading="saving" @click="submit">保存</el-button>
            </template>
        </el-dialog>
    </div>
</template>

<script>
import { ElMessage, ElMessageBox } from 'element-plus';
import {
    createDictionaryItem,
    deleteDictionaryItem,
    listDictionaries,
    updateDictionaryItem,
} from '@/api/system.js';

export default {
    name: 'DictionariesView',
    data() {
        return {
            dictionaries: [],
            loading: false,
            page: 1,
            limit: 20,
            total: 0,
            formVisible: false,
            formMode: 'create',
            saving: false,
            dictCode: '',
            form: { id: null, code: '', label: '', description: '', sort_order: 0, is_enabled: true, version: 1 },
        };
    },
    mounted() {
        this.load();
    },
    watch: {
        page() { this.load(); },
    },
    methods: {
        onPage(page) { this.page = page; },
        async load() {
            this.loading = true;
            try {
                const response = await listDictionaries(true, { limit: this.limit, offset: (this.page - 1) * this.limit });
                const result = response.data.data;
                if (result.ok) { this.dictionaries = result.dictionaries ?? []; this.total = Number(result.total ?? 0); }
                else ElMessage.error(result.error ?? '字典加载失败');
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '字典加载失败');
            } finally {
                this.loading = false;
            }
        },
        openCreate(dict) {
            this.dictCode = dict.code;
            this.formMode = 'create';
            this.form = { id: null, code: '', label: '', description: '', sort_order: 0, is_enabled: true, version: 1 };
            this.formVisible = true;
        },
        openEdit(row) {
            // 从所属字典推断 code
            const dict = this.dictionaries.find((d) => d.items.some((i) => i.id === row.id));
            this.dictCode = dict?.code ?? '';
            this.formMode = 'edit';
            this.form = { ...row, description: row.description ?? '' };
            this.formVisible = true;
        },
        async submit() {
            if (!this.form.code || !this.form.label) {
                ElMessage.warning('请填写编码和名称');
                return;
            }
            this.saving = true;
            try {
                const response =
                    this.formMode === 'create'
                        ? await createDictionaryItem(this.dictCode, {
                              code: this.form.code,
                              label: this.form.label,
                              description: this.form.description || null,
                              sort_order: this.form.sort_order,
                          })
                        : await updateDictionaryItem(this.form.id, {
                              label: this.form.label,
                              description: this.form.description || null,
                              sort_order: this.form.sort_order,
                              is_enabled: this.form.is_enabled,
                              version: this.form.version,
                          });
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '保存失败');
                    return;
                }
                ElMessage.success('已保存');
                this.formVisible = false;
                this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '保存失败');
            } finally {
                this.saving = false;
            }
        },
        async onDelete(row) {
            try {
                await ElMessageBox.confirm(`确定停用字典项「${row.label}」吗？`, '提示', { type: 'warning' });
            } catch {
                return;
            }
            try {
                const response = await deleteDictionaryItem(row.id, row.version);
                const result = response.data.data;
                if (!result.ok) {
                    ElMessage.error(result.error ?? '操作失败');
                    return;
                }
                ElMessage.success('已停用');
                this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '操作失败');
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
.dict-grid {
    display: grid;
    gap: 24px;
}
.dict-head {
    display: flex;
    align-items: flex-start;
    justify-content: space-between;
    margin-bottom: 10px;
}
.dict-head h3 {
    margin: 0;
    font-size: 14px;
}
.dict-code {
    font-size: 12px;
    color: #909399;
}
.list-footer {
    display: flex;
    justify-content: flex-end;
    margin-top: 12px;
}
</style>
