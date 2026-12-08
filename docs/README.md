# MIMI Guitar 文档索引（`docs/`）

> 本索引梳理 `docs/` 目录下的全部文档，明确区分**当前有效的架构/契约/接续指南**与**已完成的历史阶段计划及验收证据**，避免新会话误将历史计划当作待办需求。  
> 仓库全局入口与常用命令请优先查阅根目录 [`AGENTS.md`](../AGENTS.md)、[`README.md`](../README.md)、[`DEV_LOG.md`](../DEV_LOG.md) 以及 macOS 原生端说明 [`native-macos/IMPLEMENTATION-STATUS.zh-CN.md`](../native-macos/IMPLEMENTATION-STATUS.zh-CN.md) 和 [`native-macos/BUILDING.zh-CN.md`](../native-macos/BUILDING.zh-CN.md)。

---

## 1. 当前有效：架构、契约与开发接续指南

| 文档 | 说明 |
| --- | --- |
| [`mac-development-handoff.md`](mac-development-handoff.md) | Mac 本地开发接续指南（从 Windows 迁移至 macOS） |
| [`mac-next-development-backlog.md`](mac-next-development-backlog.md) | Mac 接续开发 Backlog 与后续待办 |
| [`stability-repair-audit-2026-12-08.md`](stability-repair-audit-2026-12-08.md) | 功能稳固与修复检查报告（2026-12-08，静态审计快照） |
| [`local-catalog-startup.md`](local-catalog-startup.md) | 已有本机曲库的启动与诊断（Node.js 24、数据库与音源就绪检查） |
| [`score-studio-development.md`](score-studio-development.md) | 制谱工坊（Studio）功能、格式与维护说明 |
| [`studio-format-and-hit-testing.md`](studio-format-and-hit-testing.md) | 工坊格式、练习版本与谱面定位（AlphaTab 1.8.4） |
| [`personal-data-contract.md`](personal-data-contract.md) | 个人数据集成契约（IndexedDB 事务与 `mutatePersonalData` 规范） |
| [`practice-playback-contract.md`](practice-playback-contract.md) | 练习与播放契约（`ScorePlayer`、`PracticePanel` 与音频焦点） |
| [`third-party/sonivox-soundfont/ASSET-AUDIT.md`](third-party/sonivox-soundfont/ASSET-AUDIT.md) | 第三方 SONiVOX SoundFont 音源资产审计 |
| [`third-party/sonivox-soundfont/NOTICE.md`](third-party/sonivox-soundfont/NOTICE.md) | SONiVOX SoundFont 版权与声明 |
| [`third-party/sonivox-soundfont/README-source.md`](third-party/sonivox-soundfont/README-source.md) | SONiVOX SoundFont 原始来源说明（许可文本见 [`LICENSE.txt`](third-party/sonivox-soundfont/LICENSE.txt)） |

---

## 2. 历史归档：平台总览、审计与迁移记录

以下文档记录了 2026-10 月阶段的现状审计、平台总路线及 Mac 迁移包审计事实，作为历史背景保留：

| 文档 | 说明 |
| --- | --- |
| [`platform-audit-2026-10-15.md`](platform-audit-2026-10-15.md) | 项目现状审计（2026-10-15） |
| [`platform-development-plan.md`](platform-development-plan.md) | 个人练习平台开发计划（v1.4 历史总路线） |
| [`platform-backlog-and-acceptance.md`](platform-backlog-and-acceptance.md) | 平台任务拆解与验收矩阵 |
| [`platform-implementation.md`](platform-implementation.md) | 个人练习平台实施记录 |
| [`interaction-experience-roadmap.md`](interaction-experience-roadmap.md) | 交互体验 P2 / P3 后续路线图（历史规划） |
| [`mac-handoff-plan.md`](mac-handoff-plan.md) | Mac 完整开发迁移计划 |
| [`mac-package-audit.md`](mac-package-audit.md) | Mac 交接包迁移范围与敏感边界审计（2026-10-23） |

---

## 3. 历史归档：已完成的专项开发与修复计划

以下专项计划均已对应落地并留有验收证据，仅作溯源参考：

| 文档 | 日期 / 主题 |
| --- | --- |
| [`architecture-and-fragments-plan.md`](architecture-and-fragments-plan.md) | 2026-10-16 · 练习架构与命名片段迭代 |
| [`interaction-motion-plan.md`](interaction-motion-plan.md) | 2026-10-17 · 交互细节与动效系统 P1 开发计划 |
| [`studio-interaction-polish-plan.md`](studio-interaction-polish-plan.md) | 2026-10-17 · 制谱工坊交互与可靠性优化计划 |
| [`practice-correctness-audit-plan.md`](practice-correctness-audit-plan.md) | 2026-10-17 ~ 10-18 · 练习功能正确性审计与修复计划 |
| [`expressive-motion-development-plan.md`](expressive-motion-development-plan.md) | 2026-10-18 ~ 10-19 · 全站交互与创意动效迭代计划 |
| [`fast-page-navigation-plan.md`](fast-page-navigation-plan.md) | 2026-10-19 · 页面导航速度与切换动效优化计划 |
| [`practice-touch-continuity-plan.md`](practice-touch-continuity-plan.md) | 2026-10-19 · 练习衔接、触摸操作与交互稳定性优化计划 |
| [`score-resource-delivery-plan.md`](score-resource-delivery-plan.md) | 2026-10-19 · 谱面文件加载与本地资源交付修复计划 |
| [`catalog-runtime-recovery-plan.md`](catalog-runtime-recovery-plan.md) | 2026-10-20 · 真实曲库与本地启动连接恢复计划 |
| [`playback-cursor-preview-repair-plan.md`](playback-cursor-preview-repair-plan.md) | 2026-10-20 · 播放指针层级与真实试听修复计划 |
| [`preview-duration-timbre-plan.md`](preview-duration-timbre-plan.md) | 2026-10-20 · 试听时长与音色一致性更新计划 |

---

## 4. 历史验收证据（`docs/evidence/`）

各批次验证截图、JSON 观测与脚本归档于 `docs/evidence/` 子目录：

- `evidence/architecture-fragments-2026-10-16/`（截图归档）
- [`evidence/interaction-motion-2026-10-17/README.md`](evidence/interaction-motion-2026-10-17/README.md)
- [`evidence/practice-correctness-2026-10-18/README.md`](evidence/practice-correctness-2026-10-18/README.md)
- [`evidence/expressive-motion-2026-10-18/README.md`](evidence/expressive-motion-2026-10-18/README.md)
- [`evidence/fast-navigation-2026-10-19/README.md`](evidence/fast-navigation-2026-10-19/README.md)
- [`evidence/practice-touch-2026-10-19/README.md`](evidence/practice-touch-2026-10-19/README.md)
- [`evidence/score-resource-delivery-2026-10-19/README.md`](evidence/score-resource-delivery-2026-10-19/README.md)
- [`evidence/catalog-runtime-2026-10-20/README.md`](evidence/catalog-runtime-2026-10-20/README.md)
- [`evidence/playback-repair-2026-10-20/README.md`](evidence/playback-repair-2026-10-20/README.md)
- [`evidence/preview-timbre-2026-10-20/README.md`](evidence/preview-timbre-2026-10-20/README.md)
- [`evidence/mac-handoff-2026-10-23/README.md`](evidence/mac-handoff-2026-10-23/README.md)
