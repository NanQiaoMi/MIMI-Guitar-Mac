# 功能稳固与修复检查报告

| 项目 | 内容 |
| --- | --- |
| 日期 | 2026-12-08（America/Chicago） |
| 报告状态 | **静态审计完成；运行时复核与修复尚未执行** |
| 审计对象 | Web 端（Astro/Svelte/Prisma/AlphaTab）与 macOS 原生端（SwiftUI/AppKit/WebKit/SQLite） |
| 代码基线 | `fix/macos-home-reload-on-revisit`，HEAD `ab18645`；对照基线 `origin/main`，HEAD `2083052` |
| 工作树状态 | 审计开始时干净；本次仅新增本报告与文档索引条目 |

---

## 1. 执行摘要

### 1.1 结论

当前项目**不能整体判定为“功能稳固”**，也不建议直接以“稳定版/公开分发版”对外发布。代码已经具备大量核心能力和若干有效的数据安全控制，但仍有 1 个可实际利用的安全阻断项、4 个发布/质量门禁阻断项，以及多项涉及个人数据恢复、播放器生命周期和 Studio 草稿容错的高风险项。

本报告建议采用**条件性不通过（Conditional No-Go）**：

| 目标 | 结论 | 原因 |
| --- | --- | --- |
| Web 公网或开放注册环境 | 不通过 | 文章存储型 XSS、会话硬化、限流和请求体边界未关闭 |
| Web 内部演示/本地受控环境 | 有条件可用 | 核心页面与播放代码存在，但缺少真实浏览器 E2E 门禁 |
| macOS 本机开发/内部试用 | 有条件可用 | 双架构源码编译存在，但个人库恢复、删除残留、断点竞态和 WebContent 崩溃恢复未闭环 |
| macOS 公开发布 | 不通过 | 交付版本/包/哈希链不一致风险、CI 仅编译、签名与公证未完成 |

### 1.2 风险统计

本报告共登记 **35 项风险**：

| 等级 | 数量 | 含义 |
| --- | ---: | --- |
| P0 | 5 | 安全利用、数据不可恢复或发布证据阻断 |
| P1 | 11 | 核心工作流、数据安全或发布门禁必须优先关闭 |
| P2 | 13 | 会造成错误、中断、隐私残留或可维护性下降 |
| P3 | 6 | 工程保障、可观测性或体验边界问题 |

### 1.3 最高优先级

1. **WEB-01**：登录用户发布的文章正文未先转义即通过 `set:html` 输出，存在存储型 XSS。
2. **QA-01**：macOS 交付版本、App、DMG、构建清单和文档之间存在版本/哈希链不一致风险。
3. **QA-02**：macOS CI 只做 Swift 源码编译，不验证打包、启动、播放或备份。
4. **QA-03**：Web CI 没有真实浏览器 E2E，现有路由/冒烟脚本包含 Windows 硬编码路径和弱断言。
5. **QA-04**：全库资源完整性没有进入 CI/发布门禁，readiness 只抽样 20 条仍可报告 ready。
6. **NATIVE-01/NATIVE-02**：个人资料库损坏可能阻断启动；删除个人谱/工程后原件和附件 BLOB 没有回收机制。

---

## 2. 审计范围、方法与证据边界

### 2.1 范围

本次覆盖：

- Web 端 API 路由、认证、限流、输入校验、文章渲染、个人数据备份/恢复、IBE/XHE 解码、readiness、Prisma schema 与现有测试。
- macOS 原生端 `MIMICore`、`MIMIGuitarMac`、个人 SQLite、备份/恢复、Studio 草稿、播放器桥接、WebKit 生命周期、资源 scheme、菜单快捷键和构建脚本。
- 两端 CI 工作流、测试覆盖、资源检查、交付文档、版本与发布证据。

本次不覆盖：

- 生产反向代理、CDN、TLS 终止、WAF、真实短信服务、生产数据库和真实账户。
- Developer ID 证书申请、Apple 公证服务、真实 Apple Silicon 设备、macOS 13 最低版本虚拟机。
- 完整离线曲库与媒体资源的行为验证；当前工作区缺少这些输入。
- 代码修复、依赖升级、数据库迁移和发布操作。

### 2.2 方法

本次使用三路只读审计并交叉核对：

| 审计线 | 角色 | 思考强度 | 主要范围 |
| --- | --- | --- | --- |
| Web | `web_stability_audit` | high | Web API、安全、个人数据、播放器资源边界 |
| macOS | `macos_stability_audit` | high | 原生数据、Studio、播放器、WebKit、打包 |
| QA/CI | `qa_ci_audit` | max | 测试、CI、资源、部署、发布与证据链 |

主线程对最高风险项做了二次抽查，确认列出的文件与行为在当前代码中可定位。所有行号以当前 HEAD 为准，后续编辑可能使其移动。

### 2.3 证据等级

| 等级 | 定义 | 本报告处理方式 |
| --- | --- | --- |
| 代码证据 | 直接读到调用路径、条件分支或缺少回调 | 作为事实；行号可追溯 |
| 交叉证据 | 两个以上审计视角或测试/文档相互印证 | 作为高置信度事实 |
| 推断 | 依赖部署方式、攻击者权限、磁盘状态或运行时调度 | 明确写“影响取决于/需要复现” |
| 历史证据 | 2026-10 月及更早的截图、JSON、验收记录 | 只作背景，不代替当前提交验证 |

本次**没有运行** `npm test`、`npm run test:db`、`npm run build`、`npm run resources:check`、`verify_macos_compile.sh`、打包、DMG 或任何数据库操作。因此报告中的运行影响均为待复现推断，除非另有历史证据。

---

## 3. 仓库与交付基线

### 3.1 Git 基线

| 项目 | 值 |
| --- | --- |
| 当前分支 | `fix/macos-home-reload-on-revisit` |
| 当前 HEAD | `ab18645 fix(macos): reuse Home data on revisit and pick hero once per run` |
| `origin/main` | `2083052 refactor(macos): split NativePlayerModel.swift...` |
| 当前分支相对 `origin/main` | 3 个文件、+44/−17 |
| 当前分支改动 | `AppModel.swift`、`HomeView.swift`、`IMPLEMENTATION-STATUS.zh-CN.md` |

当前分支的改动集中在首页回访数据复用和主视觉随机选择，不应与安全修复、数据恢复修复或发布门禁修复混在同一分支。

### 3.2 当前分支专项观察

| 观察 | 事实 | 结论 |
| --- | --- | --- |
| 首页数据复用 | `AppModel.swift:1061` 新增 `loadHomeIfNeeded()`，成功加载后 `homeDataIsLoaded = true` | 方向合理；需验证重新引导、失败重试、曲库切换后的失效 |
| 主视觉随机化 | `AppModel.swift:1085` 将随机选择迁移到 `pickInitialHeroIfNeeded` | 不再随首页回访重新随机；需验证多窗口/多场景 |
| 排行周期 | `AppModel.swift:1069` 按当前 `rankingPeriod` 并行加载 | 修复了固定“今日”的问题；需验证周期切换与竞态 |

本分支**未发现新的 P0**，但也没有自动化测试覆盖。报告中所有跨端 P0 主要存在于 `origin/main` 基线，因此本分支合入前应补一次首页回访回归，不能因为“首页修复通过编译”就推迟安全与数据问题。

### 3.3 当前工作区缺失输入

| 输入 | 状态 | 影响 |
| --- | --- | --- |
| `native-macos/Data/catalog.sqlite` | 缺失，且被 `.gitignore` 忽略 | 无法重放完整 macOS 包、SQLite 计数和离线曲库 |
| `public/storage/` | 缺失，且被 `.gitignore` 忽略 | 无法验证全库原谱、XHE、截图和音源引用 |
| 完整 `.app` / `.dmg` | 当前工作区不可重建 | 无法复核包内外哈希、签名、挂载和安装 |
| Apple Silicon / Intel 实机 | 本次未使用 | 无法把交叉编译等同于真实运行 |
| 生产 Web 环境 | 本次未访问 | 无法确认 XSS、限流、Cookie 的真实暴露面 |

---

## 4. 核心路径覆盖概览

| 核心路径 | 代码是否具备 | 自动门禁 | 当前证据 | 结论 |
| --- | --- | --- | --- | --- |
| 首页、搜索、曲库列表 | 是 | Node 单测 + 数据库测试 | 历史截图与 2026-10 审计 | 可用性需当前提交复核 |
| 详情、谱面渲染、播放器 | 是 | 部分 Node 单测 | 历史播放/性能证据 | 无真实浏览器 CI 播放断言 |
| 练习 A-B、提速、恢复 | 是 | 部分 Node 单测 | 历史练习证据 | 跨刷新、切曲、退出未闭环 |
| Studio 导入、编辑、保存、导出 | 是 | 部分 Node 单测 | 历史诊断与性能证据 | 单坏草稿与终止保存有风险 |
| 个人资料、备份、恢复 | 是 | Node 单测较充分 | 事务/CAS/修订设计较完整 | 删除回收和损坏恢复不足 |
| macOS 编译 | 是 | Universal 源码编译 | CI 可覆盖 | 只证明能编译 |
| macOS 打包、DMG、签名 | 是 | 无 | 历史手工记录 | 不可持续重放 |
| 公开分发 | 部分 | 无 | ad-hoc 签名历史 | 未公证、未 Gatekeeper 验收 |

---

## 5. P0 阻断项

### 5.1 WEB-01：文章存储型 XSS

**事实**

- `src/pages/api/articles.ts:15` 将 `content` 直接写入数据库；接口只校验登录、标题和最小长度。
- `src/pages/article/[id].astro:260` 的 `formatInlineHtml` 只替换 `**bold**` 和反引号，没有先转义 HTML。
- 同一页面在 `src/pages/article/[id].astro:419`、`:443`、`:446`、`:462`、`:477`、`:486` 使用 `set:html` 输出这些字符串。
- 发布页 `src/pages/publishArticle.astro:42` 直接向该接口 POST；只要登录即可发布。

**影响**

任何能在目标部署中注册并登录的用户，都可以发布包含 `<img onerror>`、`<svg onload>` 等载荷的文章。脚本会在所有访问者（包括管理员）的同源上下文中执行，可读取 IndexedDB 中的个人曲谱和练习数据、调用同源 API 或篡改页面。`httpOnly` Cookie 不能阻止同源脚本调用接口。

**建议修复与验收**

- `formatInlineHtml` 必须先转义 HTML，再只插入受控的 `<strong>`/`<kbd>` 标签，或改用默认转义 HTML 的 Markdown 渲染器。
- 发布接口增加正文长度上限、权限/审核门禁和可撤销的删除路径。
- 增加恶意载荷测试，断言页面只显示文本、不产生可执行 DOM。

### 5.2 QA-01：macOS 交付版本、包与哈希链不一致

**事实**

- `native-macos/BUILDING.zh-CN.md:11` 明确记录交付 App 被就地替换并重新 ad-hoc 签名，但同目录 DMG 和 `BUILD-MANIFEST` 未重建。
- `native-macos/BUILDING.zh-CN.md:3` 仍称 0.2.4 为当前交付；`:102` 的安装说明仍指向 0.2.3。
- `native-macos/tools/build_macos_universal_app.sh:14` 默认版本已经是 0.2.6。
- `README.md:8` 的 Release badge 仍是 v0.2.4。

**影响**

同一个版本号可能对应不同 App、DMG、资源树和哈希。用户无法根据清单确认下载包与源码、证据或签名是否一致；一旦出问题，也无法可靠回滚到同一构建输入。

**建议修复与验收**

- 从冻结的 commit 和只读资产包重新构建 App、DMG 和 `BUILD-MANIFEST`。
- 统一 `Info.plist`、构建脚本、README、安装说明和 release manifest 的版本。
- 记录 `commit + assets SHA + App SHA + DMG SHA + codesign 结果 + 时间戳`，禁止就地替换已交付 App。

### 5.3 QA-02：macOS CI 只证明可编译

**事实**

- `.github/workflows/validate-macos.yml:38` 只运行 `verify_macos_compile.sh --arch universal`。
- 同一工作流的 Shell 语法检查位于 `:28`，没有打包、启动、播放、备份或 DMG 步骤。
- `native-macos/tools/verify_macos_compile.sh` 的目标是源码编译和链接，不覆盖运行时资源。

**影响**

WebKit/AlphaTab 运行时错误、本地资源缺失、播放器无声、窗口启动失败、个人库恢复失败和 Apple Silicon 真机问题，都可以在绿色 CI 下进入发布。

**建议修复与验收**

- 增加 macOS 打包与启动冒烟任务：构建 App、启动 30–60 秒、加载受控曲库、确认进程不退出。
- 增加最小播放/备份路径验证，至少覆盖 IBE、一个 GP 样本和一次个人备份导出/恢复。
- 发布阶段再执行完整离线曲库、DMG 挂载、双架构和真实设备验收。

### 5.4 QA-03：Web 核心路径没有浏览器 E2E 门禁

**事实**

- `.github/workflows/validate.yml:40` 只运行 `npm test`，没有浏览器任务。
- `tests/test-all-routes.mjs:2` 和 `tools/smoke-test.mjs:2` 硬编码 Windows Chrome 路径。
- `tests/test-all-routes.mjs:41` 计算了错误文本，但随后只打印结果，没有失败断言。
- `tools/smoke-test.mjs:5` 硬编码真实曲谱 ID，测试依赖特定本地数据。

**影响**

曲谱 SVG 渲染、播放/暂停、A-B 循环、提速计划、Studio 保存、个人备份导入导出等核心路径，可以在没有真实浏览器交互验证的情况下合并。单元测试无法覆盖 WebKit/Chromium 的布局、音频策略和事件生命周期。

**建议修复与验收**

- 使用可在 Linux/macOS 运行的 Playwright 测试，断言路由状态、`pageerror`、控制台错误、谱面 SVG、播放进度、练习循环、Studio 保存和备份往返。
- 去掉 Windows 绝对路径和真实曲谱 ID，改用受控夹具。
- 浏览器测试失败必须返回非零退出码，不能只打印日志。

### 5.5 QA-04：全库资源完整性与 readiness 门禁不完整

**事实**

- `.github/workflows/validate.yml:36` 之后依次执行 Prisma、数据库测试、单测、类型检查和构建，但没有 `npm run resources:check`。
- `src/lib/server/readiness.ts:10` 将资源抽样上限固定为 20 条。
- `src/lib/server/readiness.ts:69` 只检查前 20 条；`:80` 把剩余引用记为 `unsampled`。
- `src/lib/server/readiness.ts:178` 在抽样无缺失时返回 `sampled`，`:189` 将 `sampled` 视为资源就绪。
- `tests/readiness.test.mjs:143` 明确断言 27 条引用中 7 条未抽样时仍为 `sampled`。

**影响**

第 21 条之后的坏谱面、缺失 XHE 或失效媒体不会阻止 readiness 通过。全库资源缺失可以表现为“健康检查 200，实际详情页 404/播放失败”。

**建议修复与验收**

- 发布门禁从数据库读取全部 `scoreUrl`、`xheUrl`、`screenshotUrl` 和音源引用，逐个核对 source/public/dist。
- readiness 对 `unsampled > 0` 显式返回 `not_ready` 或独立状态；发布门禁要求全量通过。
- 将资源核对 JSON、文件数、总字节数和 SHA 清单纳入构建/发布证据。

---

## 6. P1 高风险项

### 6.1 WEB-02：会话 Cookie 与令牌生命周期硬化不足

**事实**

- `src/lib/api.ts:28` 将 `secure` 固定为 `false`。
- `src/lib/auth.ts:5` 在未设置 `JWT_SECRET` 时回退到公开默认值；`:6` 只在 `NODE_ENV === 'production'` 时才拒绝。
- `src/lib/api.ts:27` 的 Cookie 生命周期固定为 7 天。
- `src/pages/api/auth/reset.ts:18` 改密后没有使旧令牌失效。

**影响**

HTTP 入口会明文传输会话；容器未正确注入 `NODE_ENV` 时，攻击者可用默认密钥伪造任意用户令牌；密码重置后旧会话仍可用。

**建议修复与验收**

- `secure` 按生产环境自动开启；启动时无条件校验 `JWT_SECRET` 强度。
- 用户表增加令牌版本或撤销机制，改密/重置后递增并校验。
- 增加 `Set-Cookie` 标志、默认密钥拒绝、改密后旧令牌失效测试。

### 6.2 WEB-03：限流可绕过且内存桶无界增长

**事实**

- `src/lib/rateLimit.ts:17` 直接信任 `x-forwarded-for` 的第一个值。
- `src/lib/rateLimit.ts:2` 的 `Map` 没有 TTL 清理或容量上限。
- 认证接口使用 `rateLimit` 的位置包括 `src/pages/api/auth/login.ts:8`、`register.ts:8` 和 `send-code.ts:9`。

**影响**

攻击者可以伪造不同来源 IP 绕过登录/注册限流，同时制造大量永久保留的桶键，配合同步 `scryptSync` 阻塞可放大为认证接口 DoS。

**建议修复与验收**

- 只信任受控反向代理后的真实客户端地址，或明确使用 socket 地址。
- 增加容量上限、TTL 清理或多实例共享存储。
- 增加伪造 XFF、批量键增长和限流恢复测试。

### 6.3 WEB-04：请求体与关键字段缺少统一上限

**事实**

- `src/lib/api.ts:16` 直接读取完整请求体，没有字节上限。
- `src/pages/api/articles.ts:14` 只限制正文最少 10 字，没有上限。
- `src/pages/api/search.ts:10` 的搜索词没有长度限制。
- `src/pages/api/auth/login.ts:9` 和 `register.ts:9` 的密码没有上限，随后进入同步 `scryptSync`。

**影响**

超大 JSON 会先占用内存；超长搜索词放大数据库扫描；超长密码加剧同步哈希阻塞。

**建议修复与验收**

- 在统一中间层设置请求体上限，例如 1 MiB。
- 为标题、正文、搜索词、邮箱、手机号和密码定义最大长度与格式。
- 增加超限请求、非法 JSON 和字段边界测试。

### 6.4 NATIVE-01：个人资料库或 JSON 损坏会阻断启动

**事实**

- `native-macos/Sources/MIMICore/PersonalStore.swift:73` 打开数据库并初始化 schema，但没有执行 `PRAGMA integrity_check` 或 `quick_check`。
- `PersonalStore.swift:1097` 直接解码 `personal_state.data_json`，失败后抛出错误。
- `native-macos/Sources/MIMIGuitarMac/App/AppModel.swift:305` 在 bootstrap 第 6 步读取个人快照；`:307` 进入统一错误态。
- `native-macos/Sources/MIMIGuitarMac/Views/Launch/LaunchOverlayView.swift:256` 主要提供“重试”。

**影响**

个人库损坏、JSON 截断或迁移失败时，应用可能反复启动失败。收藏、队列等旧表仍可能存在，但不会被用作降级数据；用户也没有内建的“隔离旧库、使用新库启动、导出损坏库”路径。

**建议修复与验收**

- 启动时做快速完整性检查；失败时隔离旧库而非覆盖。
- 提供“打开数据目录”“导出损坏库”“使用新库启动”和只读恢复模式。
- 增加损坏 JSON、截断 SQLite、只读目录和迁移失败测试。

### 6.5 NATIVE-02：删除个人谱/工程后附件不回收

**事实**

- `native-macos/Sources/MIMIGuitarMac/App/AppModel.swift:1341` 删除个人谱记录，但没有删除 `originals` 或 `assets`。
- `native-macos/Sources/MIMICore/PersonalStore.swift:390` 只移除工程对象，没有资产 GC。
- `native-macos/Sources/MIMICore/PersonalBackup.swift:256` 备份仍会遍历原件。
- `native-macos/Sources/MIMICore/PersonalStore.swift:696` 建立 `assets` 表，但未发现删除/引用计数路径。

**影响**

用户以为删除的原件仍留在数据库中，并可能进入完整备份；长期导入/删除会持续膨胀数据库并保留敏感内容。工程保留原件可能是产品设计，但个人谱删除没有等价说明或清理机制。

**建议修复与验收**

- 明确“删除引用”与“删除原件”的产品语义。
- 引入引用计数或资产 GC，只删除不再被任何实体引用的 BLOB。
- 删除前提示是否保留原件；备份预览显示原件数量。
- 增加删除后备份、重建、共享附件和引用计数测试。

### 6.6 QA-05：部署、迁移和回滚没有端到端演练

**事实**

- `tools/deploy-dist-safely.mjs:123` 只打包 `server` 和 `client/_astro`。
- `tools/deploy-dist-safely.mjs:241` 的健康检查只请求首页。
- `tools/deploy-dist-safely.mjs:189` 的自动回滚只处理程序文件，不处理数据库迁移或媒体。
- `src/pages/api/health.ts:3` 明确只做进程存活检查。

**影响**

新程序可能搭配旧迁移、旧 schema 或缺失媒体；首页 200 可能掩盖数据库、曲库和播放器不可用；回滚可能只恢复代码，不能恢复兼容数据。

**建议修复与验收**

- 在隔离数据库重放迁移，再执行“上一版程序 + 当前 schema/媒体”的回滚演练。
- 把 `/api/health` 和 `/api/readiness` 分开监控。
- 验证搜索、详情、原谱下载和个人数据在回滚后仍可用。

### 6.7 QA-06：观测信号不足

**事实**

- `src/pages/api/health.ts:4` 只返回 `{ status: 'alive' }`。
- `src/lib/server/readiness.ts:10` 的资源检查是抽样。
- `tools/deploy-dist-safely.mjs:241` 只探测首页。
- 当前仓库未发现统一请求 ID、结构化错误日志、错误率指标或关键资源 404 告警。

**影响**

数据库、迁移、曲库或媒体退化仍可能返回 200；发布事故无法关联到请求或谱源版本。

**建议修复与验收**

- 为 API 错误增加请求 ID、错误码和谱源 hash。
- 将 readiness 503、详情失败和播放资源 404 纳入监控。
- 发布后按小时检查错误率和核心链路。

### 6.8 QA-07：测试可静默跳过且存在弱断言

**事实**

- `tests/verified-score-soundfont.test.mjs:17`、`tests/guitar-sample-playback.test.mjs:15`、`tests/sample-note-renderer.test.mjs:20`、`tests/article-editorial-redesign.test.mjs:13` 只有在 `REQUIRE_LOCAL_ASSETS=1` 时才强制失败。
- Web CI 的 `.github/workflows/validate.yml:28` 没有设置该开关。
- `tests/search.test.mjs:76` 的分页断言是恒真式。
- `tests/test-all-routes.mjs:41` 只打印错误文本，没有断言。

**影响**

缺少曲库、SoundFont 或媒体时，测试可以显示绿色；分页和错误路径可能没有被真正验证。

**建议修复与验收**

- 增加独立的“完整资产”CI 任务，设置 `REQUIRE_LOCAL_ASSETS=1`。
- 发布门禁要求 `skip=0`，并输出 TAP/JSON 结果。
- 修复恒真断言，明确失败退出码。

### 6.9 QA-08：原生 JavaScript bundle 存在源码漂移风险

**事实**

- `native-macos/BUILDING.zh-CN.md:100` 要求修改共享入口或 TypeScript 依赖后手工重建四个 bundle。
- `native-macos/tools/build_macos_app.sh:315` 复制并校验已存在的成品，不执行在线构建。
- `native-macos/Resources/Studio/studio-runtime.bundle.js` 中仍包含旧的本机绝对路径注释。

**影响**

共享播放器或 Studio 修复可能没有进入 App；编译通过不能保证实际 WebKit 运行时是最新源码。旧路径注释不等于功能错误，但说明 bundle 可追溯性不足。

**建议修复与验收**

- 为 `ibe`、`practice-runtime`、`guitar-audio`、`studio-runtime`、`score-rendering` 建立可重复构建脚本。
- 在 CI 生成 bundle 并与仓库成品比较，有差异即失败。
- 记录每个 bundle 的输入 revision、工具版本和 SHA-256。

### 6.10 QA-09：完整交付输入不可复现

**事实**

- `native-macos/Data/catalog.sqlite` 与 `public/storage/` 都不在 Git 跟踪中。
- 当前工作区确实缺少这两个输入。
- `native-macos/tools/build_macos_app.sh:204` 硬编码期望 16,233 首曲谱和至少 8 篇文章；`:216` 要求 32,453 个资源引用全部有效。
- `native-macos/BUILDING.zh-CN.md:37` 要求构建前手工准备离线曲库和媒体。

**影响**

tag/commit 本身不能重建安装包；构建依赖某台机器的隐藏本地状态，无法证明发布包对应的完整输入。

**建议修复与验收**

- 建立独立于 Git 的只读资产包和 manifest，记录 catalog/storage 的 SHA、文件数、来源 revision。
- 从干净 checkout 使用资产包重放构建。
- 将资产包校验纳入发布门禁。

### 6.11 QA-10：状态文档与验收证据已经过期

**事实**

- `native-macos/IMPLEMENTATION-STATUS.zh-CN.md:3` 的日期是 2026-10-27，但同文件 `:7` 又记录 2026-12-06 的未发布首页改动。
- `docs/evidence` 最近提交为 `17efa28`（2026-10-24），当前已有 2026-11/12 的代码提交，但没有对应证据批次。
- 版本号冲突另见 QA-01。

**影响**

审计报告、发布决策和安装说明可能引用旧证据；无法判断某个绿色结果对应哪个提交。

**建议修复与验收**

- 每个发布候选生成 `commit + asset SHA + command + exit code + timestamp` 证据目录。
- 文档只引用同一 release manifest。
- 明确标记历史证据，禁止用“历史通过”代替当前提交验证。

---

## 7. P2/P3 风险登记

| ID | 等级 | 问题 | 关键证据 | 说明与建议 |
| --- | --- | --- | --- | --- |
| WEB-05 | P2 | IBE 解压没有输出上限 | `src/lib/ibe.node.ts:12`、`src/lib/ibe.browser.ts:6` | 压缩炸弹可能造成内存/CPU 压力；需 `maxOutputLength`、流式计数和深度/节点限制 |
| WEB-06 | P2 | readiness 抽样可能误报 ready | `src/lib/server/readiness.ts:10`、`tests/readiness.test.mjs:143` | 与 QA-04 同源；需全量或显式 `not_ready` |
| WEB-07 | P2 | API 数据库异常处理不一致 | `src/pages/api/auth/login.ts:14`、`src/pages/api/search.ts:41` | 一些路由返回 HTML 500，搜索无条件回退 demo；需统一 JSON 错误并记录原始错误 |
| WEB-08 | P2 | 账号规范化与注册并发不足 | `src/pages/api/auth/register.ts:10`、`prisma/schema.prisma:10` | 邮箱大小写/空白、手机号格式、`P2002` 冲突未统一处理 |
| WEB-09 | P2 | 下载路由存在 TOCTOU 与全量读取 | `src/pages/api/tabs/[id]/download.ts:38` | `existsSync`/`statSync`/`readFileSync` 分离；需安全 open/fstat/no-follow 和大小上限 |
| NATIVE-03 | P2 | 单个坏 Studio 草稿阻断初始恢复 | `native-macos/Sources/MIMIGuitarMac/Studio/NativeStudioModel.swift:2475` | 需逐文件容错、跳过坏文件并提供“打开草稿目录” |
| NATIVE-04 | P2 | 播放断点可能旧值覆盖新值 | `native-macos/Sources/MIMIGuitarMac/Player/NativePlayerModel+Practice.swift:78` | 缺取消/序号/串行化；成功写入会无条件清空 pending |
| NATIVE-05 | P2 | 退出应用时 Player 没有同步 flush | `native-macos/Sources/MIMIGuitarMac/App/MIMIGuitarMacApp.swift:4`、`NativePlayerModel+Practice.swift:516` | Studio 有终止通知，Player 没有等价机制；Cmd-Q 可能丢断点 |
| NATIVE-06 | P2 | WebContent 进程崩溃无恢复 | `native-macos/Sources/MIMIGuitarMac/Player/NativePlayerWebView.swift:156` | 只有导航失败回调，未实现 `webViewWebContentProcessDidTerminate` |
| NATIVE-07 | P2 | 全局 Space 可能抢占文本输入 | `native-macos/Sources/MIMIGuitarMac/App/MIMICommands.swift:55`、`NativePlayerWebView.swift:60` | 需按 first responder/焦点禁用菜单快捷键，并做真实键盘回归 |
| NATIVE-08 | P2 | 备份规范化路径使用 `preconditionFailure` | `native-macos/Sources/MIMICore/PersonalBackup.swift:202` | 用户数据路径发生异常会终止进程；应改为可抛错 |
| QA-11 | P2 | CI 触发范围有盲区 | `.github/workflows/validate-macos.yml:5`、`:10` | 共享 Web 播放器/bundle/资源脚本变更不一定触发 macOS 门禁；Web 工作流缺显式并发/超时 |
| QA-12 | P2 | 公开分发许可/签名/公证未关闭 | `native-macos/IMPLEMENTATION-STATUS.zh-CN.md:152`、`native-macos/BUILDING.zh-CN.md:9` | 字体再分发授权未证实；当前为 ad-hoc、未公证，Gatekeeper 验收未完成 |
| WEB-10 | P3 | readiness 端点公开泄露基础设施状态 | `src/pages/api/readiness.ts:7` | 返回迁移名、资源计数和缺失状态；建议内网限制或管理令牌 |
| WEB-11 | P3 | 恢复清理异常覆盖原始失败 | `src/lib/personal/backupVolumes.ts:645` | `finally` 中抛新错会丢失原始恢复错误；应合并为 `cause` |
| NATIVE-09 | P3 | 没有 Swift 自动化测试 | `native-macos/Package.swift:11` | 无 test target；SQLite 迁移、备份合并、scheme 白名单和草稿恢复无回归保护 |
| NATIVE-10 | P3 | Universal 2/签名/DMG 不在 CI | `.github/workflows/validate-macos.yml:38`、`native-macos/tools/build_macos_universal_app.sh:130` | 与 QA-02 相关；CI 绿灯不证明可安装包正确 |
| NATIVE-11 | P3 | 播放器缓存键过粗且使用持久化站点数据 | `native-macos/Sources/MIMIGuitarMac/Player/PlayerResourceSchemeHandler.swift:27`、`NativePlayerWebView.swift:27` | 静态缓存只按路径；同一进程切换资源根可能命中旧内容；需评估 `.nonPersistent()` |
| NATIVE-12 | P3 | 播放器视口宽度取窗口宽度 | `native-macos/Sources/MIMIGuitarMac/Player/NativePlayerWebView.swift:63`、`:196` | 应使用 WebView 自身宽度；侧栏/面板/窄窗口下可能导致谱面排版偏差 |

---

## 8. 已确认的正向控制

报告不能只列缺陷。以下控制已从代码中确认，应在修复时保留：

| 控制 | 证据 | 价值 |
| --- | --- | --- |
| 个人资料提交事务 + revision CAS | `native-macos/Sources/MIMICore/PersonalStore.swift:95`、`:102` | 防止旧编辑器覆盖新快照 |
| 个人资料 WAL + `synchronous=FULL` | `PersonalStore.swift:719`、`:720` | 提高崩溃一致性 |
| 附件 SHA-256、MIME、大小校验 | `PersonalStore.swift:975`、`:980`、`:982` | 防止损坏/伪造附件 |
| 备份暂存目录与取消检查 | `native-macos/Sources/MIMICore/BackupCoordinator.swift:246`、`:251` | 降低半成品导出风险 |
| 播放器资源 scheme 白名单与根目录校验 | `native-macos/Sources/MIMIGuitarMac/Player/PlayerResourceSchemeHandler.swift:132`、`:263`、`:278` | 限制本地文件读取边界 |
| 播放器导航只允许本地入口 | `native-macos/Sources/MIMIGuitarMac/Player/NativePlayerWebView.swift:136` | 防止 WebView 导航到任意页面 |
| 公开上传/自审已关闭 | `src/pages/api/upload.ts:1`、`tests/public-submissions.test.mjs:10` | 降低公网写入面 |
| 外部 Songsterr 采集停用 | `src/lib/musicResourceCollector.ts:4` | 不产生额外外部依赖和版权风险 |
| 原生构建检查曲库完整性和资源引用计数 | `native-macos/tools/build_macos_app.sh:196`、`:204`、`:216` | 打包阶段能发现部分输入不完整 |

---

## 9. 验证矩阵

以下命令是建议门禁，不是本次已执行结果。

### 9.1 快速门禁

| 检查 | 命令/操作 | 通过标准 | 证据 |
| --- | --- | --- | --- |
| 基线 | `git status --short --branch`、`git diff --check` | 工作树干净、无空白错误 | 命令输出、HEAD |
| 类型 | `npm run typecheck` | exit 0 | 完整日志 |
| 定向单测 | `node --test tests/<changed>.test.mjs` | exit 0，变更路径无 skip | TAP |
| macOS 编译 | `bash native-macos/tools/verify_macos_compile.sh --arch universal` | 双架构编译链接通过 | 编译日志、`file`/`lipo` 输出 |
| bundle 新鲜度 | 临时工作树重建 bundle 后 `git diff --exit-code` | 无差异 | diff、bundle SHA |

### 9.2 PR 门禁

| 检查 | 命令/操作 | 通过标准 | 证据 |
| --- | --- | --- | --- |
| Web 基础 | `npm ci`、`npm run prisma:generate`、隔离库 `prisma migrate deploy`、`npm run test:db`、`npm test`、`npm run typecheck`、`npm run build` | 全 exit 0，失败 0 | CI 日志、TAP |
| 数据库隔离 | `DATABASE_URL` 必须指向本地 `mimi_platform_test` | 非测试库立即失败 | 启动日志、库名 |
| 完整资产 | 资产就位后设置 `REQUIRE_LOCAL_ASSETS=1` 运行测试 | 资产相关 skip=0 | TAP、资产 SHA |
| 资源核对 | `npm run resources:check -- --source <只读源>/public/storage --public "$PWD/public/storage" --dist "$PWD/dist/client/storage"` | missing/extra/different 均为 0 | JSON manifest |
| 浏览器核心路径 | Playwright：首页、搜索、详情、播放器、练习、Studio、备份 | 无 pageerror/console error；SVG、进度、保存、恢复断言通过 | trace、截图、视频 |
| macOS 编译 | `verify_macos_compile.sh --arch universal` | 双架构通过 | CI 日志 |
| macOS 打包 | 资产就位后运行 Universal 构建 | App/DMG 生成，lipo/codesign/hdiutil verify 通过，启动 30–60 秒不退出 | BUILD-MANIFEST、SHA、日志 |

### 9.3 发布前

| 检查 | 操作 | 通过标准 | 证据 |
| --- | --- | --- | --- |
| 冻结输入 | 记录 HEAD、catalog/storage SHA、文件数 | 所有产物绑定同一 commit 和资产清单 | release manifest |
| Web 健康 | `curl` `/api/health`、`/api/readiness` | health 200；readiness 全量 ready | HTTP 状态、JSON |
| Web 数据链 | 搜索→详情→原谱/XHE | `source=catalog`；资源 200；SHA 与清单一致 | 请求日志、SHA |
| Web 交互 | 真实浏览器播放、练习、Studio、备份 | 音频产生、进度推进、刷新恢复、无静默失败 | Playwright trace |
| macOS 包 | 双架构、DMG、签名、只读挂载逐文件比对 | 包内外一致；`hdiutil verify` 通过 | 构建日志、清单 |
| macOS 功能 | 干净 Mac 安装，播放 IBE/GP/MusicXML，备份恢复，退出重开 | 启动、播放、数据可用、无崩溃 | 录屏、日志、SQLite 检查 |
| 兼容性 | Intel + Apple Silicon，macOS 13 | 双架构可启动并完成代表播放 | 机器信息、崩溃报告 |
| 回滚 | 隔离库迁移重放 + 上一版程序回滚 | 数据不丢；readiness/搜索/详情可用 | 迁移/回滚日志 |

### 9.4 发布后

| 检查 | 通过标准 |
| --- | --- |
| 存活与就绪 | `/api/health` 持续 200；`/api/readiness` 持续 ready，无 pending/failed migration |
| 核心链路 | 定时探测搜索→详情→原谱/XHE→SHA，覆盖吉他和尤克里里 |
| 错误率 | 5xx、播放资源 404、前端 pageerror 低于阈值，且可关联请求 ID |
| 安装体验 | DMG SHA 匹配；干净机安装、Gatekeeper/公证符合预期；启动并播放 |
| 观察期 | 24 小时、7 天复核崩溃、备份恢复和关键资源 |

---

## 10. 修复路线与验收口径

### 10.1 报告阶段（2–3 人日）

| 阶段 | 工作 | 产出 | 完成标准 |
| --- | --- | --- | --- |
| 0. 冻结 | 固定 commit、资产、环境和缺失项 | 基线表、证据编号 | 每个结论可追溯 |
| 1. 收集 | Web、macOS、CI 三线交叉核对 | 风险登记表、核心路径矩阵 | P0 全部有代码证据 |
| 2. 复现 | 隔离环境验证 XSS、Cookie、readiness、损坏个人库、坏草稿、断点竞态 | 复现日志、截图、命令 | P0/P1 复现或降级有理由 |
| 3. 成稿 | 撰写报告并独立复核 | 正式报告与附录 | 未验证项和残余风险明确 |

### 10.2 修复阶段（需另行确认后启动）

| 工作包 | 范围 | 依赖 | 完成标准 |
| --- | --- | --- | --- |
| F1 安全 P0 | 文章转义/发布门禁、Cookie/JWT、限流、请求体上限 | 无 | 恶意 HTML 只显示文本；Secure Cookie；默认密钥拒绝；边界测试通过 |
| F2 原生数据 | 个人库完整性、损坏隔离、附件 GC、删除语义 | F1 可并行 | 损坏库不阻断启动；删除后备份不残留未声明原件 |
| F3 播放器/Studio | 草稿逐文件容错、断点串行化、退出 flush、WebContent 恢复、Space 焦点 | F2 | 单坏草稿不阻断列表；旧断点不能覆盖新断点；Cmd-Q 后可恢复 |
| F4 质量门禁 | Swift tests、Playwright、全库资源、bundle 新鲜度 | 资源输入就位 | skip=0；资源缺失即失败；共享变更触发 macOS 门禁 |
| F5 发布 | Universal 2/DMG、签名/公证、release manifest、版本文档 | F4 | 干净 Mac 安装启动；哈希链一致；文档不再指向旧版本 |

预计修复工作量 **5–10 人日**，不含 macOS 正式签名、公证和 Apple Silicon 真机等待时间。

### 10.3 建议分支拆分

| 分支 | 内容 |
| --- | --- |
| `docs/stability-audit-2026-12-08` | 本报告与索引，不含源码 |
| `fix/web-article-xss` | 文章转义、发布门禁、回归测试 |
| `fix/web-auth-hardening` | Cookie、JWT、限流、请求体边界 |
| `fix/macos-personal-recovery` | 个人库完整性、损坏恢复、附件 GC |
| `fix/macos-player-persistence` | 断点写入队列、终止 flush、WebContent 恢复 |
| `ci/stability-gates` | Playwright、Swift tests、全库资源、bundle 新鲜度 |
| `release/macos-0.2.6` | 打包、签名/公证、manifest 与文档同步 |

当前分支 `fix/macos-home-reload-on-revisit` 不应吸收上述改动；报告和修复应使用独立分支。

---

## 11. 未验证项与报告阻塞

### 11.1 本次未执行

- 未运行 Web 单测、数据库测试、类型检查、构建、资源检查。
- 未运行 macOS 编译、打包、DMG、签名和启动。
- 未启动 Web 开发服务器或真实浏览器。
- 未修改数据库、未导入个人资料、未运行迁移。

### 11.2 需要外部输入才能关闭

| 项目 | 需要什么 | 影响章节 |
| --- | --- | --- |
| 完整 macOS 包 | `native-macos/Data/catalog.sqlite`、`public/storage/` | QA-01、QA-02、QA-04、QA-09 |
| 全库资源 | 生产/导出曲库和媒体只读副本 | WEB-06、QA-04 |
| 公网部署 | 反向代理、TLS、真实 IP 头配置 | WEB-01、WEB-02、WEB-03 |
| 公开发布 | Developer ID、公证、干净 Mac | QA-01、QA-12 |
| 真机兼容 | Intel、Apple Silicon、macOS 13 | NATIVE-01、NATIVE-04、NATIVE-12 |
| 真实账户 | 受控测试账号、隔离数据库 | WEB-01、WEB-02 |

### 11.3 结论边界

本报告能确认**代码路径与门禁缺口**，不能确认所有运行时故障已经发生，也不能替代修复后的验收。最准确的当前判断是：

> 项目具备较强的核心功能基础和个人数据事务设计，但尚未形成可重复的安全、数据恢复和发布证据链；在 P0/P1 关闭前，不应标记为稳定版或公开分发版。

---

## 12. 附录

### 12.1 关键文件索引

| 领域 | 文件 |
| --- | --- |
| Web 文章 API | `src/pages/api/articles.ts` |
| Web 文章渲染 | `src/pages/article/[id].astro` |
| Web 会话 | `src/lib/api.ts`、`src/lib/auth.ts` |
| Web 限流 | `src/lib/rateLimit.ts` |
| Web readiness | `src/lib/server/readiness.ts`、`tests/readiness.test.mjs` |
| Web 资源解码 | `src/lib/ibe.node.ts`、`src/lib/ibe.browser.ts` |
| 原生个人库 | `native-macos/Sources/MIMICore/PersonalStore.swift` |
| 原生备份 | `native-macos/Sources/MIMICore/PersonalBackup.swift`、`BackupCoordinator.swift` |
| 原生 Studio | `native-macos/Sources/MIMIGuitarMac/Studio/NativeStudioModel.swift` |
| 原生播放器 | `native-macos/Sources/MIMIGuitarMac/Player/NativePlayerModel+Practice.swift`、`NativePlayerWebView.swift` |
| 原生菜单 | `native-macos/Sources/MIMIGuitarMac/App/MIMICommands.swift` |
| 原生构建 | `native-macos/tools/build_macos_app.sh`、`build_macos_universal_app.sh` |
| CI | `.github/workflows/validate.yml`、`validate-macos.yml` |
| 部署 | `tools/deploy-dist-safely.mjs`、`src/pages/api/health.ts` |

### 12.2 本次未执行的命令

```sh
npm test
npm run test:db
npm run typecheck
npm run build
npm run resources:check
bash native-macos/tools/verify_macos_compile.sh --arch universal
bash native-macos/tools/build_macos_universal_app.sh
```

### 12.3 审计子代理

| 代理 | 思考强度 | 状态 |
| --- | --- | --- |
| `web_stability_audit` | high | 已完成只读审计 |
| `macos_stability_audit` | high | 已完成只读审计 |
| `qa_ci_audit` | max | 已完成只读审计 |

### 12.4 维护约定

- 本报告是 2026-12-08 的静态审计快照，不随修复自动更新。
- 修复完成后，应在同一证据目录追加修复前后证据，不覆盖本报告。
- 任何“已通过”结论必须绑定 commit、资产 SHA、命令、退出码和时间戳。
- 历史截图、历史 JSON 和旧版本安装包不得替代当前提交的验收。
