import { markdownToPlainText } from '../../shared/markdown.js';

function escapeHtml(value) {
    return String(value ?? '')
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&#39;');
}

export function tenantInvitationTemplate({
    tenantName,
    inviterName,
    link,
    expiresAt,
    accountPending,
}) {
    const title = accountPending ? '激活账号并加入租户' : '租户成员邀请';
    const action = accountPending
        ? '请打开以下链接，设置密码并激活账号后加入租户。'
        : '请打开以下链接，登录后接受邀请并加入租户。';
    const safeTenant = escapeHtml(tenantName || '租户');
    const safeInviter = escapeHtml(inviterName || '租户管理员');
    const safeLink = escapeHtml(link);
    const safeExpires = escapeHtml(expiresAt || '24 小时内');

    const text = [
        title,
        '',
        `${safeInviter} 邀请你加入「${safeTenant}」。`,
        action,
        '',
        link,
        '',
        `有效期至：${expiresAt || '24 小时内'}`,
        '如果这不是你预期的邀请，请忽略本邮件。',
    ].join('\n');

    const html = `<!doctype html>
<html lang="zh-CN">
  <body style="margin:0;padding:0;background:#f4f6fa;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',sans-serif;color:#303133;">
    <div style="max-width:560px;margin:32px auto;padding:0 16px;">
      <div style="background:#ffffff;border:1px solid #e4e7ed;border-radius:10px;padding:28px;">
        <h2 style="margin:0 0 16px;font-size:20px;color:#1f2d3d;">${escapeHtml(title)}</h2>
        <p style="margin:0 0 12px;font-size:14px;line-height:1.7;">
          ${safeInviter} 邀请你加入「<strong>${safeTenant}</strong>」。
        </p>
        <p style="margin:0 0 20px;font-size:14px;line-height:1.7;">${escapeHtml(action)}</p>
        <p style="margin:0 0 24px;">
          <a href="${safeLink}" style="display:inline-block;padding:11px 22px;background:#409eff;color:#ffffff;text-decoration:none;border-radius:6px;font-size:14px;">
            ${accountPending ? '设置密码并激活' : '接受邀请'}
          </a>
        </p>
        <p style="margin:0 0 8px;font-size:12px;color:#909399;">如果按钮无法点击，请复制以下链接到浏览器：</p>
        <p style="margin:0 0 20px;font-size:12px;word-break:break-all;color:#409eff;">${safeLink}</p>
        <p style="margin:0 0 8px;font-size:12px;color:#909399;">有效期至：${safeExpires}</p>
        <p style="margin:0;font-size:12px;color:#c0c4cc;">如果这不是你预期的邀请，请忽略本邮件。</p>
      </div>
    </div>
  </body>
</html>`;

    return { title, text, html };
}

export function iotAlertTemplate({ title, body, link, event }) {
    const safeTitle = escapeHtml(title);
    const safeBody = escapeHtml(String(body ?? '').slice(0, 4000));
    const safeLink = escapeHtml(link);
    const actionLabel = event === 'resolved' ? '查看告警记录' : '查看并处理告警';
    const text = [title, '', String(body ?? '').slice(0, 4000), '', actionLabel, link].join('\n');
    const html = `<!doctype html>
<html lang="zh-CN">
  <body style="margin:0;padding:0;background:#f4f6fa;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',sans-serif;color:#303133;">
    <div style="max-width:560px;margin:32px auto;padding:0 16px;">
      <div style="background:#ffffff;border:1px solid #e4e7ed;border-radius:10px;padding:28px;">
        <h2 style="margin:0 0 14px;font-size:20px;color:#1f2d3d;">${safeTitle}</h2>
        <div style="font-size:14px;line-height:1.8;white-space:pre-wrap;">${safeBody}</div>
        <p style="margin:22px 0 0;">
          <a href="${safeLink}" style="display:inline-block;padding:10px 20px;background:#409eff;color:#ffffff;text-decoration:none;border-radius:6px;font-size:14px;">${actionLabel}</a>
        </p>
      </div>
    </div>
  </body>
</html>`;
    return { title: safeTitle, text, html };
}

export function mailTestTemplate() {
    return {
        title: 'mtap 邮件配置测试',
        text: '这是一封来自 mtap 平台的配置测试邮件。如果你收到此邮件，说明 SMTP 配置可用。',
        html: '<p>这是一封来自 <strong>mtap 平台</strong>的配置测试邮件。</p><p>如果你收到此邮件，说明 SMTP 配置可用。</p>',
    };
}

export function announcementTemplate({ title, body, link, tenantName }) {
    const safeTitle = escapeHtml(title);
    const plainBody = markdownToPlainText(body).slice(0, 4000);
    const safeBody = escapeHtml(plainBody);
    const safeLink = escapeHtml(link);
    const text = [
        title,
        '',
        plainBody,
        '',
        '查看公告：',
        link,
        '',
        tenantName ? `来自「${tenantName}」` : '来自 mtap 平台',
    ].join('\n');
    const html = `<!doctype html>
<html lang="zh-CN">
  <body style="margin:0;padding:0;background:#f4f6fa;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',sans-serif;color:#303133;">
    <div style="max-width:560px;margin:32px auto;padding:0 16px;">
      <div style="background:#ffffff;border:1px solid #e4e7ed;border-radius:10px;padding:28px;">
        <h2 style="margin:0 0 14px;font-size:20px;color:#1f2d3d;">${safeTitle}</h2>
        <div style="font-size:14px;line-height:1.8;white-space:pre-wrap;">${safeBody}</div>
        <p style="margin:22px 0 0;">
          <a href="${safeLink}" style="display:inline-block;padding:10px 20px;background:#409eff;color:#ffffff;text-decoration:none;border-radius:6px;font-size:14px;">查看公告</a>
        </p>
        <p style="margin:16px 0 0;font-size:12px;color:#909399;">${escapeHtml(tenantName || 'mtap 平台')}</p>
      </div>
    </div>
  </body>
</html>`;
    return { title: safeTitle, text, html };
}
