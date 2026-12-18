export class ExpressionError extends Error {
    constructor(message) {
        super(message);
        this.name = 'ExpressionError';
    }
}

const FUNCTIONS = new Set(['abs', 'round', 'ceil', 'floor', 'sqrt', 'pow', 'min', 'max']);
const REF_RAW_PATTERN = /^[a-z0-9][a-z0-9_-]{0,63}\.[a-z0-9][a-z0-9_-]{0,63}$/;
const REF_VIRTUAL_PATTERN = /^calc:[a-z0-9][a-z0-9_-]{1,63}$/;

function tokenize(text) {
    const tokens = [];
    let index = 0;
    while (index < text.length) {
        const char = text[index];
        if (/\s/.test(char)) {
            index += 1;
            continue;
        }
        if (char === '{') {
            const end = text.indexOf('}', index + 1);
            if (end === -1) throw new ExpressionError('点位引用缺少 }');
            const ref = text.slice(index + 1, end).trim();
            if (!REF_RAW_PATTERN.test(ref) && !REF_VIRTUAL_PATTERN.test(ref)) {
                throw new ExpressionError(`无效的点位引用: ${ref}`);
            }
            tokens.push({ type: 'ref', value: ref });
            index = end + 1;
            continue;
        }
        if (/[0-9]/.test(char)) {
            const match = /^[0-9]+(?:\.[0-9]+)?/.exec(text.slice(index));
            tokens.push({ type: 'num', value: match[0] });
            index += match[0].length;
            continue;
        }
        if (/[a-zA-Z_]/.test(char)) {
            const match = /^[a-zA-Z_][a-zA-Z0-9_]*/.exec(text.slice(index));
            const fn = match[0].toLowerCase();
            if (!FUNCTIONS.has(fn)) throw new ExpressionError(`不支持的函数: ${match[0]}`);
            tokens.push({ type: 'fn', value: fn });
            index += match[0].length;
            continue;
        }
        if ('+-*/%(),'.includes(char)) {
            tokens.push({ type: 'op', value: char });
            index += 1;
            continue;
        }
        throw new ExpressionError(`不支持的字符: ${char}`);
    }
    tokens.push({ type: 'eof' });
    return tokens;
}

export function parseExpression(text) {
    if (typeof text !== 'string' || !text.trim()) {
        throw new ExpressionError('表达式不能为空');
    }
    if (text.length > 1000) {
        throw new ExpressionError('表达式过长');
    }
    const tokens = tokenize(text);
    let cursor = 0;
    const peek = () => tokens[cursor];
    const consume = () => tokens[cursor++];
    const expectOp = (value) => {
        const token = consume();
        if (token.type !== 'op' || token.value !== value) {
            throw new ExpressionError(`期望 ${value}`);
        }
    };
    const parseLevel = (nextLevel, operators) => {
        let node = nextLevel();
        while (peek().type === 'op' && operators.includes(peek().value)) {
            const op = consume().value;
            const right = nextLevel();
            node = { t: 'bin', op, l: node, r: right };
        }
        return node;
    };
    const parsePrimary = () => {
        const token = consume();
        if (token.type === 'num') {
            return { t: 'num', v: token.value };
        }
        if (token.type === 'ref') {
            return { t: 'ref', v: token.value };
        }
        if (token.type === 'fn') {
            expectOp('(');
            const args = [];
            if (!(peek().type === 'op' && peek().value === ')')) {
                for (;;) {
                    args.push(parseExpressionLevel());
                    if (peek().type === 'op' && peek().value === ',') {
                        consume();
                        continue;
                    }
                    break;
                }
            }
            expectOp(')');
            if (args.length < 1 || args.length > 8) {
                throw new ExpressionError('函数参数数量不正确');
            }
            return { t: 'call', fn: token.value, args };
        }
        if (token.type === 'op' && token.value === '(') {
            const node = parseExpressionLevel();
            expectOp(')');
            return node;
        }
        throw new ExpressionError('表达式语法错误');
    };
    const parseUnary = () => {
        const token = peek();
        if (token.type === 'op' && (token.value === '+' || token.value === '-')) {
            consume();
            return { t: 'un', op: token.value, e: parseUnary() };
        }
        return parsePrimary();
    };
    const parseTerm = () => parseLevel(parseUnary, ['*', '/', '%']);
    const parseAdditive = () => parseLevel(parseTerm, ['+', '-']);
    const parseExpressionLevel = () => parseAdditive();

    const ast = parseExpressionLevel();
    if (peek().type !== 'eof') {
        throw new ExpressionError('表达式包含多余内容');
    }
    return ast;
}
