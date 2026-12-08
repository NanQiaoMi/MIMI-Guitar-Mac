# MIMI Guitar

<p align="center">
  <strong>专为吉他与尤克里里乐手、创作者打造的高性能互动乐谱系统与跨平台桌面应用</strong>
</p>

<p align="center">
  <a href="https://github.com/NanQiaoMi/MIMI-Guitar-Mac/releases"><img src="https://img.shields.io/badge/Release-v0.2.6%20(Universal%202)-0969da.svg" alt="Latest Release" /></a>
  <img src="https://img.shields.io/badge/macOS-13.0+-black.svg" alt="macOS 13.0+" />
  <img src="https://img.shields.io/badge/Architecture-Universal%202%20(Apple%20Silicon%20%2B%20Intel)-6f42c1.svg" alt="Universal 2" />
  <img src="https://img.shields.io/badge/Web-Astro%205%20%2B%20Svelte%205-1a7f37.svg" alt="Web Stack" />
  <img src="https://img.shields.io/badge/License-MIT-gray.svg" alt="License" />
</p>

<p align="center">
  <a href="#-核心功能">核心功能</a> •
  <a href="#-系统架构">系统架构</a> •
  <a href="#-快速开始">快速开始</a> •
  <a href="#-macos-原生构建">原生构建</a> •
  <a href="#-开源许可">开源许可</a>
</p>

---

## 📌 项目介绍

**MIMI Guitar** 是一套面向吉他与尤克里里演奏者、乐理学习者和制谱创作者的数字乐谱解决方案。项目采用现代化的软件工程架构与优雅的纸质书卷视觉风格，提供 **Web 端应用** 与 **macOS 原生桌面端** 双重体验：

- **高性能乐谱引擎**：基于深度定制的 AlphaTab 与 Web Audio API，实现毫秒级时钟调度与连续平滑自动滚屏（Continuous Follow-Scroll），彻底告别切小节跳帧与指针微抖。
- **全格式与音频合成**：支持 Guitar Pro 全系列、MusicXML 及自研高压缩乐谱格式；内置经典 GM 采样音源，支持各声部独立混音、Capo 变调与 50%~200% 高保真无级变速。
- **专业演练套件**：专为突破指法瓶颈打造的 A-B 循环攻坚、渐进式递增提速训练器（Speed Trainer）以及练习日志留痕。
- **全离线与本地优先**：原生 macOS 版开箱内置 16,000+ 首曲目数据库，不依赖网络与外部服务即可离线秒开；个人数据支持符合规范的分卷备份与跨设备无损迁移。

<p align="center">
  <img src="docs/images/main-home.png" alt="MIMI Guitar 主界面与曲库检索" />
  <br />
  <sub><b>书卷质感主界面</b> · 16,000+ 精选曲谱检索、快捷指令与热门榜单</sub>
</p>

---

## 🌟 核心功能

### 1. 交互式乐谱播放器
- **全格式解析**：支持 Guitar Pro（`.gp`, `.gp3`–`.gp8`, `.gpx`）、`.musicxml`、自研 `.ibe` 矢量谱及 `.xhe` 和弦谱。
- **声学合成与混音**：各音轨独立控制（音量 / 静音 / 独奏）、实时节拍器对拍伴奏、Capo 变调夹移调运算。
- **自适应视觉卷轴**：高清晰度矢量乐谱排版，配合纸质墨韵底纹，支持全屏沉浸演练模式。

### 2. 动态指板与和弦系统
- **动态指法映射**：播放时琴颈位置毫秒级同步点亮当前声部所处品位与音符。
- **和弦库与即时试听**：内置常用大调、小调与扩展和弦图谱，点击指板或和弦卡片即可触控发声对照。

### 3. 个人智能练琴套件 (Practice Suite)
- **A-B 循环攻坚**：自由选定乐句小节设置循环区间，支持保存为命名练习片段与独立备忘。
- **阶梯式提速训练器**：设定循环遍数与速度步进（例如每练习 2 次平稳提速 5%），科学建立肌肉记忆。
- **练琴历史与续练**：自动记录各曲目累计练琴时长与速度达成度，防误触退出保护，一键“继续上次”。

### 4. 制谱工坊与排版导出 (Score Studio)
- **交互式制谱**：支持电脑键盘与虚拟指板双向录入音符，实时校验小节节拍与音值。
- **多轨混音与歌词排版**：双轨对齐的歌词抽屉，和弦调色板快捷插拔，本地草稿实时容灾暂存。
- **高清矢量导出**：支持标准乐谱格式导出及 CoreGraphics 高清矢量 A4 PDF 打印。

### 5. 原生 macOS 桌面深度优化
- **双架构支持**：Universal 2 架构，原生适配 Apple Silicon (M1/M2/M3/M4) 与 Intel 芯片。
- **极速离线体验**：内置 SQLite 曲库索引与随包媒体，采用专有方案本地解析，脱离网络秒级响应。

### 界面与功能预览

<table>
  <tr>
    <td width="50%" align="center">
      <img src="docs/images/tab-library.png" alt="曲库与多维筛选" />
      <br />
      <sub><b>曲库与多维筛选</b> · 按难度、类型、调性、调弦与谱型快速检索</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/images/score-player.png" alt="交互式乐谱播放器" />
      <br />
      <sub><b>交互式乐谱播放器</b> · 六线谱/简谱并排、无级变速、变调夹与矢量 PDF 导出</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="docs/images/fretboard-chords.png" alt="动态虚拟指板与和弦系统" />
      <br />
      <sub><b>动态虚拟指板</b> · 玫瑰木/黑檀木/枫木/宣纸材质切换，演奏品位实时点亮</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/images/score-studio.png" alt="制谱工坊 Score Studio" />
      <br />
      <sub><b>制谱工坊 (Score Studio)</b> · 24 品实况指板录谱、和弦速选与小节实时校验</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="docs/images/ukulele-catalog.png" alt="尤克里里曲库与筛选" />
      <br />
      <sub><b>尤克里里曲库</b> · 独立 4 弦 GCEA 曲谱库、难度与谱型多维筛选</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/images/global-search.png" alt="全局曲谱检索" />
      <br />
      <sub><b>全局曲谱检索</b> · 跨吉他、尤克里里与专栏文章的即时搜索与分类统计</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="docs/images/capo-transpose-menu.png" alt="变调夹与移调设置" />
      <br />
      <sub><b>变调夹与移调</b> · 支持 Capo 1–6 品、降半调调弦与实时移调运算</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/images/chord-diagrams-inscore.png" alt="谱面和弦指法图" />
      <br />
      <sub><b>谱面和弦指法图</b> · 在六线谱上方同步渲染自定义和弦指法与按弦品位</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="docs/images/multitrack-mixer.png" alt="多音轨分层混音" />
      <br />
      <sub><b>多音轨分层混音</b> · 各声部独立开关、静音（Mute）、独奏（Solo）与音量调节</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/images/xhe-chord-sheet.png" alt="弹唱和弦节奏谱" />
      <br />
      <sub><b>弹唱和弦节奏谱 (.xhe)</b> · 清晰标注扫弦节奏型、分段标记与和弦图谱</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="docs/images/practice-speed-trainer.jpg" alt="A-B 循环与渐进提速训练器" />
      <br />
      <sub><b>A-B 循环与渐进提速</b> · 设定起止小节、步进 BPM 与每级圈数，科学攻克难点</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/images/player-fullscreen.png" alt="全屏沉浸演练模式" />
      <br />
      <sub><b>全屏沉浸演练</b> · 隐藏冗余导航，高对比度实时高亮当前小节与演奏光标</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="docs/images/studio-instrument-create.jpg" alt="制谱工坊多乐器新建" />
      <br />
      <sub><b>多乐器制谱新建</b> · 一键创建 6 弦民谣吉他、4 弦尤克里里与 4 弦电贝斯工程</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/images/studio-lyrics-align.jpg" alt="歌词智能吸附与对齐" />
      <br />
      <sub><b>歌词智能吸附对齐</b> · 自动按字分词对齐音符节拍，内置修订冲突保护</sub>
    </td>
  </tr>
</table>

---

## 🏗️ 系统架构

```mermaid
flowchart TB
  subgraph Clients["应用终端"]
    Web["🌐 Web 端<br/>Astro 5 SSR + Svelte 5 Runes + Tailwind v4"]
    Mac["🍎 macOS 原生端<br/>SwiftUI / AppKit + WebKit 自定义协议桥"]
  end
  subgraph Core["🎼 共享乐谱与音频处理中枢"]
    AlphaTab["定制 AlphaTab 1.8.4 渲染管线<br/>Canvas / SVG 矢量排版"]
    Audio["Web Audio API + Blob Worker<br/>SONiVOX 多轨合成 / 变速变调"]
    Sync["rAF 平滑跟谱控制器 + 动态虚拟指板"]
  end
  subgraph Data["💾 数据持久化"]
    PG["PostgreSQL + Prisma 6 (Web)"]
    SQLite["内置 SQLite 3 离线曲库 (macOS)"]
  end
  Web --> Core
  Mac --> Core
  Web --> PG
  Mac --> SQLite
```

### 技术选型矩阵

| 维度 | 技术栈 | 作用与特点 |
| :--- | :--- | :--- |
| **前端框架** | Astro 5 + Svelte 5 | 兼顾 SSR 首屏极速加载与 Svelte Runes 响应式零运行时交互开销 |
| **样式与设计** | Tailwind CSS v4 | 极简书卷质感排印，支持标准减弱动效（prefers-reduced-motion） |
| **乐谱引擎** | AlphaTab 1.8.4 (Custom) | 深度定制排版流水线，消除切节抖动与重绘性能瓶颈 |
| **音频管线** | Web Audio API + SONiVOX | 支持独立音轨混音、Capo 变调、50%~200% 无级变速与 Blob Worker 合成 |
| **桌面运行时** | SwiftUI + AppKit + WebKit | 纯原生窗口外壳与系统事件分发，Universal 2 双架构支持 |
| **数据存储** | SQLite 3 (原生) / PostgreSQL (Web) | 原生内置曲库毫秒级全文检索，网页端采用 Prisma 6 ORM |

---

## 🚀 快速开始

### 方式一：下载 macOS 原生桌面版（推荐）

直接下载预编译好的 Universal 2 DMG 镜像，无需任何开发环境依赖：

1. 从 [GitHub Releases](https://github.com/NanQiaoMi/MIMI-Guitar-Mac/releases) 下载最新版本 `MIMI-Guitar-macOS-universal2.dmg`。
2. 双击打开镜像，将 `MIMI Guitar.app` 拖入 `Applications` 文件夹即可完成安装。

> [!TIP]
> **macOS 安全提示**：如初次打开提示未经验证，请在访达（Finder）中按住 `Control` 键单击应用并选择“打开”。

---

### 方式二：本地运行 Web 开发环境

#### 1. 前置要求
- **Node.js**：`>= 24.0.0`
- **Docker Desktop**（可选，用于运行本地 PostgreSQL 曲库服务）

#### 2. 安装与启动
```bash
# 进入工程目录
cd project

# 安装依赖
npm ci

# 生成 Prisma 客户端
npm run prisma:generate

# 启动本地开发服务 (http://localhost:4321)
npm run dev
```

#### 3. 生产环境构建与验证
```bash
# 静态类型检查
npm run typecheck

# 单元测试运行
npm test

# 生产环境打包
npm run build
```

---

## 🔨 macOS 原生构建

若需从源码构建 macOS 原生 Universal 2 应用程序与 DMG 安装包：

```bash
cd project

# 1. 编译乐谱渲染核心 Bundle
node native-macos/tools/build_score_rendering_bundle.mjs

# 2. 编译 Universal 2 原生 App 与 DMG 镜像
# 构建脚本直接调用 swiftc 交叉编译 x86_64 与 arm64，产物默认输出至工作区上层 ../../Native-Mac-0.2.6/（可用 MIMI_MAC_OUTPUT_DIR 覆盖）
bash native-macos/tools/build_macos_universal_app.sh --replace
```

---

## 📄 开源许可

- **项目源码**：采用 [MIT License](LICENSE) 协议开源。
- **乐谱底层**：感谢 [@coderline/alphatab](https://github.com/CoderLine/alphaTab) 开源社区的技术底座支持。
- **音源资产**：集成采样音源遵循开放分发许可规范（详见 `docs/third-party/`）。
- **设计规范**：视觉排版遵循现代编辑设计系统规范。
