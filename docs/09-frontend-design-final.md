# 前端页面与工程设计规范 V1.0

> 状态：设计定稿；适用平台管理端、租户管理端。依赖阶段一至八，本文不改变数据库授权模型。示例为实现参考，未运行验证。

## 1. 技术栈与部署

| 项目 | 规范 |
| --- | --- |
| 框架 | Vue 3，Options API，JavaScript，禁止混用业务 Composition API |
| 构建 | Vite，锁定依赖版本，npm ci |
| UI | Element Plus，统一主题变量与中文语言包 |
| 路由 | Vue Router 4，history 模式 |
| 状态 | Pinia，Option Store |
| HTTP | Axios，统一实例及拦截器 |
| 验收 | 受影响应用的生产构建通过，提供测试代码示例，页面交互由使用者手动验证并反馈 |
| 部署 | 两个独立站点，各自同源反向代理 /api，独立 Cookie 与 CSP |

平台端与租户端独立构建、独立登录受众，不共享令牌。公共组件通过 workspace 包共享，不共享运行时 Store。生产 history fallback 仅用于页面路径，不拦截 /api。静态带 hash 资源长期缓存，入口 HTML 不长期缓存。开发代理模拟同源。

## 2. 工程目录

```text
web-platform/                 # 平台端
web-tenant/                   # 租户端（同构目录）
  src/
    api/                     # 按业务模块封装 HTTP
    assets/
    components/              # 本端公共组件
    layouts/                 # AppLayout、AuthLayout
    router/                  # 静态路由、动态路由注册、守卫
    stores/                  # auth、tenant、permission、preferences
    views/                   # 按模块划分页面
    directives/              # v-permission，仅展示控制
    utils/                   # http、format、validation
    styles/                  # tokens、reset、layout
    App.vue
    main.js
  tests/
packages/web-shared/          # 无身份状态的组件、格式化、校验工具
```

文件名组件 PascalCase，工具 camelCase，目录 kebab-case。页面负责组合和交互，API 模块负责传输，Store 负责跨页面状态；禁止页面直接拼接任意 API 地址或存储敏感凭证。业务组件优先复用，不建立无意义的通用抽象。

## 3. 页面布局与视觉规范

```mermaid
flowchart TD
    A[应用框架] --> B[顶部栏：面包屑、通知、账号]
    A --> C[侧边栏：授权菜单]
    A --> D[主内容区]
    D --> E[页面标题与主要操作]
    D --> F[查询区]
    D --> G[表格或详情]
    G --> H[分页或加载更多]
```

| 元素 | 默认规范 |
| --- | --- |
| 侧边栏 | 240px，折叠 64px |
| 顶栏 | 56px，固定在应用布局内 |
| 内容区 | 桌面 24px 内边距，小屏 16px |
| 间距 | 4/8/12/16/24/32px |
| 字号 | 正文 14px，辅助 12px，标题 20px |
| 圆角 | 6px，使用统一主题 token |
| 主题 | 主色 #409EFF，成功/警告/危险沿用 Element Plus 语义色 |
| 响应式 | 1200px 以下压缩布局，768px 以下侧栏抽屉、表格横向滚动 |

默认浅色主题，暂不引入暗色和多标签页缓存。状态必须同时有文字，不只依赖颜色。表单 label、键盘焦点、弹窗焦点恢复、错误提示及可访问名称必须完整。时间按用户时区展示，审计页可切换 UTC；日期筛选转换为明确 UTC 半开区间。

## 4. 页面清单

| 模块 | 平台端页面 | 租户端页面 |
| --- | --- | --- |
| 认证 | 登录、MFA、找回密码、邀请接受、个人中心、会话 | 登录、邀请接受、找回密码、个人中心、会话、MFA |
| 首页 | 租户/订阅运营概览 | 当前租户概览、用量 |
| 平台权限 | 平台成员、邀请、角色、权限目录、菜单目录 | 不提供 |
| 租户治理 | 租户列表、详情、开通/暂停/关闭 | 租户设置、所有者交接 |
| 组织 | 不提供任意租户业务浏览 | 部门树、成员、邀请、岗位 |
| 产品订阅 | 产品、功能、配额、套餐版本、订阅、特殊授权 | 当前订阅、权益、用量 |
| 租户权限 | 不提供通用代操作 | 角色、权限及数据范围、成员授权 |
| 公共能力 | 参数、字典、文件、公告、通知、队列运维 | 参数、字典扩展、文件、公告、通知 |
| 审计 | 平台操作、安全事件、授权范围内审计管理、导出归档 | 本租户操作审计、授权导出 |

菜单目录、权限目录、已发布套餐版本默认只读；是否可编辑以对应阶段接口契约为准。仪表盘仅展示有专用聚合接口的数据，不通过批量拉取明细拼接统计。

## 5. 路由、登录与权限

静态路由：登录、邀请、找回密码、403、404、错误页。动态菜单由后端返回 route/component key，前端使用静态白名单映射组件，不执行任意字符串或远程代码。菜单不是权限证明。刷新页面先恢复会话，再获取租户成员、权限、菜单，注册动态路由后重新匹配目标路径。租户切换取消旧请求、清空业务缓存和动态路由、重新加载授权；旧响应按租户 generation 丢弃。

```javascript
const viewMap = {
  'tenant.members': () => import('@/views/members/MemberList.vue'),
  'tenant.roles': () => import('@/views/roles/RoleList.vue')
}
export function resolveView(key) {
  return Object.hasOwn(viewMap, key) ? viewMap[key] : null
}
```

Access Token 仅内存保存；Refresh Token 为服务端 Secure、HttpOnly、SameSite=Strict Cookie。刷新和注销按阶段二进行 Origin/CSRF 校验。禁止 localStorage、URL、日志存放令牌。401 仅对可恢复的访问令牌错误触发一次刷新；刷新接口不进入自身重试。标签页使用 Web Locks（支持时）协调刷新并通过 BroadcastChannel 通知状态变化；不支持可靠协调时禁止自动并行刷新，严格轮换失败后重新登录。不得将令牌写入持久存储。平台 MFA 强制，近期认证由数据库判定，前端根据明确错误进入认证流程。

权限按钮通过服务端有效权限集合判断；功能权益与 RBAC 同时满足才展示入口。数据范围由后端过滤，不在前端下载全量数据后筛选。403 不刷新令牌；权限变更后重新获取菜单。退出清理 Store、路由、请求和内存令牌。

## 6. 页面交互模板

| 页面类型 | 规范 |
| --- | --- |
| 列表 | 查询、重置、稳定游标、加载态、空态、错误重试 |
| 编辑 | 表单校验、提交锁、服务端字段错误、版本冲突提示 |
| 详情 | 分组描述、状态、关联信息、授权操作 |
| 部门树 | 懒加载或受限整树、移动前确认、禁止非法父节点 |
| 角色授权 | 权限树与数据范围联动，禁止授权超出自身范围 |
| 套餐版本 | 草稿编辑、发布确认、发布后只读 |
| 文件 | 上传进度、扫描状态、失败重试、ready 后才可下载 |
| 审计 | 时间区间、事件类型、主体、request_id、异步导出 |

危险操作显示对象名称、影响范围和确认；所有者交接、平台高风险操作遵循双人/近期认证流程。409 保留未提交内容，提示重新加载并人工合并，禁止自动覆盖。列表游标不伪装成任意页跳转；查询条件变化重置游标。金额、BIGINT ID、精确配额值保持字符串，不用 Number 强转。

```vue
<template>
  <el-button :loading="saving" :disabled="saving" @click="save">保存</el-button>
</template>
<script>
import { updateMember } from '@/api/members'
export default {
  props: { member: { type: Object, required: true } },
  data() { return { saving: false } },
  methods: {
    async save() {
      if (this.saving) return
      this.saving = true
      try {
        await updateMember(this.member.id, { version: this.member.version })
        this.$emit('saved')
      } finally { this.saving = false }
    }
  }
}
</script>
```

示例仅展示提交锁，实际表单需加入允许修改的字段及校验，错误由统一处理器和页面字段提示协作处理。

## 7. HTTP 与状态管理

统一响应 `{code, data, request_id}`，错误展示由稳定 code 映射中文，不直接展示数据库错误。HTTP 401/403/404/409/422/429 分别处理认证、权限、不可见资源、冲突、校验、限流。配额错误遵循第五阶段具体契约。请求使用 AbortController，搜索防抖，禁止无条件重试写请求；支持幂等的写操作重试必须沿用原幂等键。

```javascript
import axios from 'axios'
export const http = axios.create({ baseURL: '/api', timeout: 15000 })
export function attachAuth(getToken) {
  http.interceptors.request.use(config => {
    const token = getToken()
    if (token) config.headers.Authorization = `Bearer ${token}`
    return config
  })
}
```

实际认证模块须隔离刷新请求并实现 single-flight、CSRF、一次重试及受众校验；上例不代表完整认证实现。Store 只保存跨页面必要状态；租户缓存键必须含 tenant ID，退出和切换时清理。偏好可持久化但不得包含敏感业务数据。

## 8. 安全、性能与质量

禁止 v-html 渲染不可信内容；公告默认纯文本，若未来支持富文本须采用白名单净化。禁止任意跳转地址；签名下载 URL 只短期使用且不记录日志。生产 CSP、HTTPS、禁止不必要第三方脚本。路由懒加载、组件按需加载、长列表虚拟化、图片按需加载；性能预算在 CI 建立基线，默认首屏自有 JS gzip 目标 300 KiB（按实际依赖测量调整）。

| 验收项 | 通过标准 |
| --- | --- |
| 登录 | 两端受众隔离，刷新失败可恢复到登录 |
| 租户切换 | 旧请求、旧菜单、旧缓存均不污染新租户 |
| 权限 | 隐藏无权按钮，直接访问仍由服务端拒绝 |
| 表单 | 重复提交、字段错误、版本冲突可处理 |
| 列表 | 空态、异常、分页、取消请求正常 |
| 安全 | 无持久化令牌、无不可信 HTML、无敏感日志 |
| 构建 | 两端 lint、单测、构建、关键 E2E 通过 |

## 9. 实施顺序与边界

先搭建 workspace、主题、布局、HTTP 和认证；再完成平台端成员/角色/租户治理；随后完成租户组织、订阅、租户权限；最后公共能力和审计。每模块以对应数据库 API 契约为准，先联调再验收。本文自主选定 Vite、Pinia、Axios、浅色主题及布局尺寸；尚未生成实际项目或验证浏览器兼容性。
