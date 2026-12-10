# 004 两端 Web

- 日期：2026-12-10
- 实现批次：平台端与租户端 Web（五步实施顺序的第 4 批）
- 关联设计文档：[09 前端设计](../09-frontend-design-final.md)、[10 后端架构](../10-backend-architecture-design-final.md)

## 实现范围

建立两个独立构建、独立部署的前端骨架：

- `web-platform`：平台受众登录、主框架、权限展示、平台 me。
- `web-tenant`：租户受众登录、主框架、我的租户列表与成员身份查询。
- 共用约定：Vue 3 Options API + JavaScript + Vite + Element Plus + Vue Router history + Pinia Option Store + 统一 Axios 客户端。
- 认证状态：access token 仅内存；refresh 走 HttpOnly Cookie；401 单次刷新与 single-flight；登出清理 Store、路由与内存 token。
- 菜单：后端返回的组件 key 经过静态白名单 `viewMap` 解析，动态注册为 `app` 的子路由；`v-permission` 仅控制展示。
- 开发同源代理 `/api`，生产同源部署。

不包含：完整业务页面、文件上传、审计导出、暗色主题、前端自动化测试框架。

## 设计依据与契约冲突

- 采用文档 09 的目录结构、`baseURL:'/api'`、240px 侧栏 / 56px 顶栏 / 24px 内容内边距、主题色 `#409EFF`。
- 采用文档 09 的 `viewMap` 白名单模式，不执行后端下发的任意字符串或远程代码。
- 文档 09 验收条目包含 lint/单测/E2E，但 `AGENTS.md` 规定前端不引入自动化框架、测试脚本或 CI 测试任务；本批以两端生产构建通过为验收条件，测试示例由使用者手动验证。
- 页面交互由使用者手动验证；本批不声明已完成浏览器交互验收。

## 落地内容

两个应用各自包含：

- `package.json`、`vite.config.js`、`index.html`
- `src/main.js`、`src/App.vue`
- `src/router/{index.js,viewMap.js}`
- `src/stores/auth.js`
- `src/utils/http.js`
- `src/api/{auth.js,platform.js 或 tenant.js}`
- `src/layouts/{AppLayout.vue,AuthLayout.vue}`
- `src/views/{Login.vue,Home.vue,Forbidden.vue,NotFound.vue}`
- `src/directives/permission.js`
- `src/styles/{tokens.css,reset.css}`

关键决策：

- 两个应用端口分别为 5173 / 5174，均把 `/api` 代理到 3000。
- Cookie 名称由后端区分（`platform_refresh` / `tenant_refresh`），前端不共享 token 或 Store。
- silent refresh 在路由守卫中尝试一次；失败则跳转到登录页，不循环重试。

## 验证

已在 005「运行验证」批次实际执行，结果见 [005 运行验证](005-run-verification.md)：

- `npm run build -w web-platform`：通过。
- `npm run build -w web-tenant`：通过。
- 构建告警：Home.vue 同时被静态与动态导入；首屏 gzip 约 369 KiB，超过 300 KiB 目标，列为优化项。
- 启动时补充：两个 Vite 开发服务器显式绑定 `127.0.0.1`，确保 `/api` 代理与访问地址一致。
- 未验证：浏览器页面交互，由使用者手动验证并反馈。

## 后续

- 005：安装依赖、执行迁移与种子、运行测试、构建两端应用并汇总结果。
