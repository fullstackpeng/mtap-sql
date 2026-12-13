# 042 两端布局滚动与租户端界面能力对齐

- 日期：2026-12-13
- 实现批次：平台端/租户端布局滚动修复 + 租户端设置、主题、头像与折叠菜单对齐
- 关联实现记录：[013 平台端侧边栏折叠](013-platform-sidebar-collapse-ux.md)、[018 刷新保持当前页、头像菜单与系统设置](018-profile-settings-and-route-refresh.md)、[019 主题切换与全屏](019-theme-and-fullscreen.md)

## 实现范围

本批只改前端，不涉及数据库、接口与权限契约：

- 两端统一固定布局：
  - 顶部导航与页签固定；
  - 左侧品牌与「系统设置」固定；
  - 左侧菜单独立滚动；
  - 右侧内容区域独立滚动；
  - 页面不再整体滚动。
- 租户端对齐平台端界面能力：
  - 侧边栏折叠样式、图标尺寸、居中校正和折叠动画；
  - 同步 `AppIcon` 图标路径与缺失图标；
  - 本地偏好存储、夜间模式、系统设置页、个人资料页；
  - 头像下拉菜单、主题按钮、全屏按钮；
  - 会话恢复、主动续期和过期提示；
  - 列表页接入默认分页大小偏好。
- 补充平台端和租户端新页面的暗色样式覆盖。
- 修正折叠态菜单图标对齐偏移（按当前 Element Plus 实际渲染改为 `-7.5px`）。

不包含：租户动态菜单、移动端抽屉侧栏、业务页面交互改造。

## 设计依据与契约冲突

- 文档 09 规定侧边栏 240px、折叠 64px；本批保留宽度，只调整滚动容器和折叠态排布。
- 文档 09 要求菜单为体验入口、实际授权由服务端执行；本批租户端仍使用静态菜单，动态菜单留待后续批次。
- 文档 09 允许本地保存非敏感界面偏好；租户端新增 `tenant.preferences`，只保存侧栏、分页和主题，不保存令牌或业务数据。
- Access Token 仍只保存在内存；租户端补齐平台端已有的过期前续期和会话失效提示。
- 本批未新增数据库迁移或接口签名。

## 落地内容

### 布局与滚动

- `web-platform/src/layouts/AppLayout.vue`
  - `app-shell / app-aside / content-shell` 固定为 `100vh`；
  - 菜单 `overflow-y:auto`，内容区独立滚动；
  - `tab-bar` 移出 `el-main`，固定在内容区顶部；
  - 增加菜单/内容滚动条样式。
- `web-tenant/src/layouts/AppLayout.vue`
  - 同样调整滚动容器；
  - 补齐折叠态样式、图标居中、`menuFold/menuUnfold`、`title/aria-label`；
  - 「系统设置」改为固定底部路由入口；
  - 头像改为下拉菜单；
  - 主题、全屏、设置按钮接真实功能。
- `web-platform/src/styles/reset.css`
- `web-tenant/src/styles/reset.css`
  - `html / body / #app` 高度 100%。

### 租户端界面能力

- `web-tenant/src/components/AppIcon.vue`：同步平台端图标路径，补齐 `sun / fullscreenExit / menuFold / menuUnfold`。
- `web-tenant/src/utils/preferences.js`（新增）：`tenant.preferences` 本地偏好。
- `web-tenant/src/styles/dark.css`（新增）：租户端暗色模式。
- `web-tenant/src/main.js`
  - 先绑定 `attachAuth`，再安装路由；
  - 引入 Element Plus 暗色变量和 `dark.css`；
  - 监听主题偏好切换 `html.dark`；
  - Access Token 过期前主动续期。
- `web-tenant/src/utils/http.js`：导出 single-flight `refreshSession()`。
- `web-tenant/src/utils/session-flag.js`（新增）：非敏感会话标记。
- `web-tenant/src/stores/auth.js`
  - 保存 `expiresAt`；
  - 自动选择第一个租户；
  - 维护会话标记。
- `web-tenant/src/router/index.js`
  - 增加 `/settings`、`/profile`；
  - 会话失效提示与清理。
- `web-tenant/src/views/Settings.vue`（新增）
- `web-tenant/src/views/Profile.vue`（新增）
- `web-tenant/src/views/{RoleList,MemberGrants,RbacEvents}.vue`：接入默认分页大小偏好。

### 暗色样式

- `web-platform/src/styles/dark.css`
  - 补充 Element Plus 卡片/表格变量；
  - 覆盖产品、套餐、订阅、权益页面新增 class。
- `web-tenant/src/styles/dark.css`
  - 覆盖租户端布局、订阅卡片、角色/授权/事件页面和表单组件。

## 验证

| 检查 | 命令/方式 | 结果 |
| --- | --- | --- |
| 平台端生产构建 | `npm run build -w web-platform` | 通过 |
| 租户端生产构建 | `npm run build -w web-tenant` | 通过 |
| 平台端布局 | 浏览器查看 `.app-shell` 高度、菜单/内容 overflow | 页面不再整体滚动；菜单和内容独立滚动 |
| 租户端布局 | 同上 | 页面不再整体滚动；菜单和内容独立滚动 |
| 平台端折叠 | 点击收起菜单 | 侧栏 64px，图标 24px，tooltip 图标与其他图标中心一致 |
| 租户端折叠 | 点击收起菜单 | 侧栏 64px，图标 24px，居中一致 |
| 平台端夜间模式 | 点击月亮按钮 | `html.dark=true`，产品页标题/卡片变暗 |
| 租户端夜间模式 | 点击月亮按钮 | `html.dark=true`，设置页卡片背景为 `#1d1e1f`，角色页表格为暗色变量 |
| 租户端系统设置 | 直接访问 `/settings` | 页面加载、刷新保持登录，设置项正常 |
| 租户端头像下拉 | 点击头像 | 显示“个人资料 / 系统设置 / 退出登录” |
| 租户端个人资料 | 访问 `/profile` | 展示当前租户、成员、登录状态和过期时间 |
| 会话刷新 | 租户端刷新 `/settings` | 无 403/401，自动恢复会话 |

验证基于生产构建与浏览器实际渲染；未引入自动化测试框架或 CI 任务。

## 未验证 / 后续

- 移动端与 768px 以下抽屉侧栏未实现。
- 租户端仍使用静态菜单，未接入 `tenant.menus` 动态菜单和路由权限注入。
- 夜间模式已覆盖当前主要页面；后续新增页面仍需继续补充 `dark.css` 选择器。
- 未在真实桌面浏览器验证全屏进入/退出；无头浏览器只能验证按钮和异常提示路径。
- 未执行数据库与后端测试，本批无数据库/接口变更。
