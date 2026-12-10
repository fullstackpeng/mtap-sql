// 将 UTC ISO 时间串格式化为 yyyy-MM-dd HH:mm:ss。
// 保留原始 UTC 时间值，不做本地时区换算；非预期格式原样返回。
export function formatDateTime(value) {
    if (typeof value !== 'string' || value.length === 0) {
        return '';
    }
    const matched = /^(\d{4}-\d{2}-\d{2})T(\d{2}:\d{2}:\d{2})/.exec(value);
    return matched ? `${matched[1]} ${matched[2]}` : value;
}
