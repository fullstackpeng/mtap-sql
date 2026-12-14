export const AUDIENCE_LABELS = {
    platform: '平台成员',
    all_tenants: '全部租户',
    selected_tenants: '指定租户',
};

export const STATUS_LABELS = {
    draft: '草稿',
    published: '已发布',
    withdrawn: '已撤回',
};

export const STATUS_TAG_TYPES = {
    draft: 'warning',
    published: 'success',
    withdrawn: 'info',
};

export function audienceLabel(value) {
    return AUDIENCE_LABELS[value] ?? value ?? '-';
}

export function statusLabel(value) {
    return STATUS_LABELS[value] ?? value ?? '-';
}

export function statusTagType(value) {
    return STATUS_TAG_TYPES[value] ?? 'info';
}

export function formatBytes(bytes) {
    const value = Number(bytes);
    if (!Number.isFinite(value) || value <= 0) return '-';
    if (value < 1024) return `${value} B`;
    if (value < 1024 * 1024) return `${(value / 1024).toFixed(1)} KB`;
    return `${(value / 1024 / 1024).toFixed(1)} MB`;
}

export function previewKind(contentType, name) {
    const type = String(contentType ?? '').toLowerCase();
    const extension = String(name ?? '').toLowerCase().split('.').pop();
    if (type.startsWith('image/') || ['png', 'jpg', 'jpeg', 'webp'].includes(extension)) {
        return 'image';
    }
    if (type === 'application/pdf' || extension === 'pdf') return 'pdf';
    if (type.startsWith('text/') || ['txt', 'md', 'csv'].includes(extension)) return 'text';
    return null;
}
