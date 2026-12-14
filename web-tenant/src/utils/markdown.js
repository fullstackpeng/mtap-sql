const BLOCK_START = /^(#{1,6}\s+|>\s?|[-*+]\s+|\d+\.\s+|```|---+|\*\*\*+|___+)/;

function escapeHtml(value) {
    return String(value ?? '')
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&#39;');
}

function createInlineRenderer() {
    const tokens = [];
    const token = (html) => {
        const key = `\u0001${tokens.length}\u0002`;
        tokens.push(html);
        return key;
    };

    return function renderInline(input) {
        let text = String(input ?? '');
        text = text.replace(/`([^`\n]+)`/g, (_, code) => token(`<code>${escapeHtml(code)}</code>`));
        text = text.replace(/!\[([^\]]*)\]\(([^)\s]+)(?:\s+"[^"]*")?\)/g, (_, alt) =>
            token(escapeHtml(alt)),
        );
        text = text.replace(
            /\[([^\]]+)\]\(([^)\s]+)(?:\s+"[^"]*")?\)/g,
            (match, label, url) => {
                if (!/^(https?:\/\/|mailto:)/i.test(url)) return label;
                return token(
                    `<a href="${escapeHtml(url)}" target="_blank" rel="noopener noreferrer">${escapeHtml(label)}</a>`,
                );
            },
        );
        text = escapeHtml(text)
            .replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>')
            .replace(/__([^_]+)__/g, '<strong>$1</strong>')
            .replace(/(^|[^*])\*([^*\n]+)\*/g, '$1<em>$2</em>')
            .replace(/(^|[^_])_([^_\n]+)_/g, '$1<em>$2</em>')
            .replace(/~~([^~]+)~~/g, '<del>$1</del>');
        return text.replace(/\u0001(\d+)\u0002/g, (_, index) => tokens[Number(index)]);
    };
}

export function renderMarkdown(source) {
    const normalized = String(source ?? '').replace(/\r\n?/g, '\n');
    const lines = normalized.split('\n');
    const renderInline = createInlineRenderer();
    const out = [];
    let index = 0;

    while (index < lines.length) {
        const line = lines[index];
        if (/^\s*$/.test(line)) {
            index += 1;
            continue;
        }

        if (/^\s*```/.test(line)) {
            const code = [];
            index += 1;
            while (index < lines.length && !/^\s*```/.test(lines[index])) {
                code.push(lines[index]);
                index += 1;
            }
            if (index < lines.length) index += 1;
            out.push(`<pre><code>${escapeHtml(code.join('\n'))}</code></pre>`);
            continue;
        }

        const heading = /^(#{1,6})\s+(.*)$/.exec(line);
        if (heading) {
            const level = heading[1].length;
            out.push(`<h${level}>${renderInline(heading[2])}</h${level}>`);
            index += 1;
            continue;
        }

        if (/^\s*(?:-{3,}|\*{3,}|_{3,})\s*$/.test(line)) {
            out.push('<hr>');
            index += 1;
            continue;
        }

        if (/^\s*>\s?/.test(line)) {
            const quote = [];
            while (index < lines.length && /^\s*>\s?/.test(lines[index])) {
                quote.push(lines[index].replace(/^\s*>\s?/, ''));
                index += 1;
            }
            out.push(`<blockquote>${quote.map(renderInline).join('<br>')}</blockquote>`);
            continue;
        }

        if (/^\s*[-*+]\s+/.test(line)) {
            const items = [];
            while (index < lines.length && /^\s*[-*+]\s+/.test(lines[index])) {
                items.push(renderInline(lines[index].replace(/^\s*[-*+]\s+/, '')));
                index += 1;
            }
            out.push(`<ul>${items.map((item) => `<li>${item}</li>`).join('')}</ul>`);
            continue;
        }

        if (/^\s*\d+\.\s+/.test(line)) {
            const items = [];
            while (index < lines.length && /^\s*\d+\.\s+/.test(lines[index])) {
                items.push(renderInline(lines[index].replace(/^\s*\d+\.\s+/, '')));
                index += 1;
            }
            out.push(`<ol>${items.map((item) => `<li>${item}</li>`).join('')}</ol>`);
            continue;
        }

        const paragraph = [];
        while (
            index < lines.length &&
            !/^\s*$/.test(lines[index]) &&
            !BLOCK_START.test(lines[index]) &&
            paragraph.length < 200
        ) {
            paragraph.push(renderInline(lines[index]));
            index += 1;
        }
        if (!paragraph.length) {
            paragraph.push(renderInline(lines[index]));
            index += 1;
        }
        out.push(`<p>${paragraph.join('<br>')}</p>`);
    }

    return out.join('');
}

export function markdownPreviewText(source) {
    return String(source ?? '')
        .replace(/```([\s\S]*?)```/g, '$1')
        .replace(/[#>*_`~\-]/g, ' ')
        .replace(/\s+/g, ' ')
        .trim();
}
