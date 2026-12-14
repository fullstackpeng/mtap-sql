// 公告正文只接受安全 Markdown 子集；数据库保存 Markdown 源码，不保存 HTML。
// 前端渲染器会再次转义所有 HTML，这里在写入前移除原始 HTML 标签和不安全链接目标。

const HTML_TAG = /<\/?[a-zA-Z][^>]*>/g;
const LINK = /\]\(\s*([^)\s]+)((?:\s+"[^"]*")?)\s*\)/g;

function safeLinkTarget(target) {
    return /^https?:\/\//i.test(target) || /^mailto:/i.test(target);
}

export function sanitizeAnnouncementMarkdown(input) {
    if (typeof input !== 'string') return '';
    let text = input.replace(/\r\n?/g, '\n').replace(/\u0000/g, '');
    text = text.replace(HTML_TAG, '');
    text = text.replace(LINK, (match, target, title) => {
        if (safeLinkTarget(target)) return match;
        return `](#${title ?? ''})`;
    });
    return text.trim();
}

export function markdownToPlainText(input) {
    return String(input ?? '')
        .replace(/```[\s\S]*?```/g, (block) => block.replace(/```[^\n]*\n?/g, '').replace(/```/g, ''))
        .replace(/`([^`]*)`/g, '$1')
        .replace(/!\[([^\]]*)\]\([^)]*\)/g, '$1')
        .replace(/\[([^\]]*)\]\(([^)]*)\)/g, '$1（$2）')
        .replace(/^#{1,6}\s+/gm, '')
        .replace(/^>\s?/gm, '')
        .replace(/^[-*+]\s+/gm, '• ')
        .replace(/^\d+\.\s+/gm, '')
        .replace(/(\*\*|__)(.*?)\1/g, '$2')
        .replace(/(\*|_)(.*?)\1/g, '$2')
        .replace(/^[-*_]{3,}\s*$/gm, '')
        .trim();
}
