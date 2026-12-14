<template>
    <div class="storage-page">
        <div class="page-head">
            <div>
                <h2>文件存储</h2>
                <p>公告附件统一写入默认存储；可配置本地目录和多个 S3 兼容服务商。</p>
            </div>
            <div>
                <el-button @click="load">刷新</el-button>
                <el-button type="primary" @click="openCreate">新增存储</el-button>
            </div>
        </div>

        <el-card shadow="never">
            <el-table :data="storages" size="small">
                <el-table-column prop="name" label="名称" min-width="150" />
                <el-table-column label="类型" width="110">
                    <template #default="{ row }">{{ providerLabel(row.provider) }}</template>
                </el-table-column>
                <el-table-column label="默认" width="70">
                    <template #default="{ row }">
                        <el-tag v-if="row.is_default" type="success" size="small">默认</el-tag>
                        <span v-else>-</span>
                    </template>
                </el-table-column>
                <el-table-column label="启用" width="70">
                    <template #default="{ row }">
                        <el-tag :type="row.is_enabled ? 'success' : 'info'" size="small">
                            {{ row.is_enabled ? '启用' : '停用' }}
                        </el-tag>
                    </template>
                </el-table-column>
                <el-table-column label="配置" min-width="240">
                    <template #default="{ row }">{{ configSummary(row) }}</template>
                </el-table-column>
                <el-table-column label="密钥" width="90">
                    <template #default="{ row }">{{ row.has_secret ? row.secret_hint || '已保存' : '-' }}</template>
                </el-table-column>
                <el-table-column label="更新时间" min-width="160">
                    <template #default="{ row }">{{ formatDateTime(row.updated_at) }}</template>
                </el-table-column>
                <el-table-column label="操作" width="140">
                    <template #default="{ row }">
                        <el-button link type="primary" @click="openEdit(row)">编辑</el-button>
                        <el-button link type="info" :loading="testingId === row.id" @click="test(row)">测试</el-button>
                    </template>
                </el-table-column>
            </el-table>
        </el-card>

        <el-dialog v-model="dialogVisible" :title="form.id ? '编辑文件存储' : '新增文件存储'" width="620px">
            <el-form :model="form" label-width="110px">
                <el-form-item label="名称" required>
                    <el-input v-model="form.name" maxlength="100" placeholder="例如：本地附件目录、阿里云 OSS" />
                </el-form-item>
                <el-form-item label="类型" required>
                    <el-radio-group v-model="form.provider">
                        <el-radio-button label="local">本地目录</el-radio-button>
                        <el-radio-button label="s3">S3 兼容</el-radio-button>
                    </el-radio-group>
                </el-form-item>

                <template v-if="form.provider === 'local'">
                    <el-form-item label="根目录" required>
                        <el-input v-model="form.root_path" placeholder="例如 D:/mtap-files 或 /var/lib/mtap/files" />
                    </el-form-item>
                </template>

                <template v-else>
                    <el-form-item label="Endpoint" required>
                        <el-input v-model="form.endpoint" placeholder="https://s3.example.com" />
                    </el-form-item>
                    <el-form-item label="Region">
                        <el-input v-model="form.region" placeholder="us-east-1" />
                    </el-form-item>
                    <el-form-item label="Bucket" required>
                        <el-input v-model="form.bucket" placeholder="mtap-announcements" />
                    </el-form-item>
                    <el-form-item label="对象前缀">
                        <el-input v-model="form.prefix" placeholder="可选，例如 mtap" />
                    </el-form-item>
                    <el-form-item label="Access Key" required>
                        <el-input v-model="form.access_key_id" autocomplete="off" />
                    </el-form-item>
                    <el-form-item label="Secret Key">
                        <el-input
                            v-model="form.secret_access_key"
                            type="password"
                            show-password
                            autocomplete="new-password"
                            :placeholder="form.id && form.has_secret ? '留空表示保持现有密钥' : '请输入 Secret Key'"
                        />
                    </el-form-item>
                    <el-form-item v-if="form.id && form.has_secret" label="清除密钥">
                        <el-checkbox v-model="form.clear_secret">删除已保存的 Secret Key</el-checkbox>
                    </el-form-item>
                    <el-form-item label="Path Style">
                        <el-switch v-model="form.path_style" />
                        <span class="hint">MinIO 等自建服务通常需要开启；云厂商通常关闭。</span>
                    </el-form-item>
                </template>

                <el-form-item label="启用">
                    <el-switch v-model="form.is_enabled" />
                </el-form-item>
                <el-form-item label="设为默认">
                    <el-switch v-model="form.is_default" />
                </el-form-item>
            </el-form>
            <template #footer>
                <el-button @click="dialogVisible = false">取消</el-button>
                <el-button type="primary" :loading="saving" @click="save">保存</el-button>
            </template>
        </el-dialog>
    </div>
</template>

<script>
import { ElMessage } from 'element-plus';
import { createFileStorage, listFileStorages, testFileStorage, updateFileStorage } from '@/api/files';
import { formatDateTime } from '@/utils/format.js';

function emptyForm() {
    return {
        id: null,
        version: null,
        name: '',
        provider: 'local',
        is_default: false,
        is_enabled: true,
        has_secret: false,
        root_path: '',
        endpoint: '',
        region: 'us-east-1',
        bucket: '',
        prefix: '',
        path_style: true,
        access_key_id: '',
        secret_access_key: '',
        clear_secret: false,
    };
}

export default {
    name: 'PlatformFileStorage',
    data() {
        return {
            storages: [],
            dialogVisible: false,
            saving: false,
            testingId: null,
            form: emptyForm(),
        };
    },
    mounted() {
        this.load();
    },
    methods: {
        formatDateTime,
        providerLabel(provider) {
            return provider === 's3' ? 'S3 兼容' : '本地目录';
        },
        configSummary(row) {
            const config = row.config ?? {};
            if (row.provider === 'local') return config.root_path || '-';
            const endpoint = config.endpoint ?? '-';
            const bucket = config.bucket ? `/${config.bucket}` : '';
            const prefix = config.prefix ? `（前缀 ${config.prefix}）` : '';
            return `${endpoint}${bucket}${prefix}`;
        },
        async load() {
            try {
                const response = await listFileStorages();
                this.storages = response.data.data.items ?? [];
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '存储配置加载失败');
            }
        },
        openCreate() {
            this.form = emptyForm();
            this.form.is_default = this.storages.length === 0;
            this.dialogVisible = true;
        },
        openEdit(row) {
            const config = row.config ?? {};
            this.form = {
                id: row.id,
                version: row.version,
                name: row.name,
                provider: row.provider,
                is_default: row.is_default,
                is_enabled: row.is_enabled,
                has_secret: row.has_secret,
                root_path: config.root_path ?? '',
                endpoint: config.endpoint ?? '',
                region: config.region ?? 'us-east-1',
                bucket: config.bucket ?? '',
                prefix: config.prefix ?? '',
                path_style: config.path_style !== false,
                access_key_id: config.access_key_id ?? '',
                secret_access_key: '',
                clear_secret: false,
            };
            this.dialogVisible = true;
        },
        payload() {
            const base = {
                name: this.form.name.trim(),
                provider: this.form.provider,
                is_default: this.form.is_default,
                is_enabled: this.form.is_enabled,
            };
            if (this.form.provider === 'local') {
                base.root_path = this.form.root_path.trim();
            } else {
                Object.assign(base, {
                    endpoint: this.form.endpoint.trim(),
                    region: this.form.region.trim() || 'us-east-1',
                    bucket: this.form.bucket.trim(),
                    prefix: this.form.prefix.trim(),
                    path_style: this.form.path_style,
                    access_key_id: this.form.access_key_id.trim(),
                    secret_access_key: this.form.secret_access_key || null,
                    clear_secret: this.form.clear_secret,
                });
            }
            if (this.form.id) base.version = this.form.version;
            return base;
        },
        async save() {
            if (!this.form.name.trim()) {
                ElMessage.warning('请填写名称');
                return;
            }
            if (this.form.provider === 'local' && !this.form.root_path.trim()) {
                ElMessage.warning('请填写本地根目录');
                return;
            }
            this.saving = true;
            try {
                const payload = this.payload();
                const response = this.form.id
                    ? await updateFileStorage(this.form.id, payload)
                    : await createFileStorage(payload);
                if (!response.data.data.ok) {
                    ElMessage.error(response.data.data.error ?? '保存失败');
                    return;
                }
                ElMessage.success(this.form.id ? '存储配置已更新' : '存储配置已创建');
                this.dialogVisible = false;
                await this.load();
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '保存失败');
            } finally {
                this.saving = false;
            }
        },
        async test(row) {
            this.testingId = row.id;
            try {
                const response = await testFileStorage(row.id);
                if (!response.data.data.ok) {
                    ElMessage.error(response.data.data.error ?? '连接测试失败');
                    return;
                }
                ElMessage.success('连接测试通过');
            } catch (error) {
                ElMessage.error(error.response?.data?.code ?? '连接测试失败');
            } finally {
                this.testingId = null;
            }
        },
    },
};
</script>

<style scoped>
.storage-page { display: flex; flex-direction: column; gap: 16px; }
.page-head { display: flex; justify-content: space-between; align-items: flex-start; }
.page-head h2 { margin: 0; font-size: 20px; color: #1f2d3d; }
.page-head p { margin: 6px 0 0; font-size: 13px; color: #909399; }
.hint { margin-left: 10px; font-size: 12px; color: #909399; }
</style>
