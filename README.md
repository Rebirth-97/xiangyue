<p align="center">
  <img src="docs/app_icon.png" width="116" height="116" alt="享乐 XiangYue Icon" />
</p>

<h1 align="center">享乐 · XiangYue Music</h1>

<p align="center">
  <strong>享乐（<code>xiǎng yuè</code>）—— 享受音乐</strong><br/>
  一款基于 Flutter 构建的高颜值异型流体界面、无损音频直出、多库组合管理与实时情绪感知音乐播放器<br/>
  <sub>Android Application ID: <code>com.xiangyue.daoyan.music</code></sub>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Flutter-3.50+-02569B?logo=flutter&logoColor=white" alt="Flutter" />
  <img src="https://img.shields.io/badge/Package-com.xiangyue.daoyan.music-00C83C" alt="Package" />
  <img src="https://img.shields.io/badge/Platform-Android%20%7C%20Web-26BE63" alt="Platform" />
  <img src="https://img.shields.io/badge/License-Apache--2.0-blue" alt="License" />
</p>

<p align="center">
  📖 <a href="docs/USER_GUIDE.md"><strong>完整 App 使用教程（手势 / 曲库 / 音源 / 反馈 / 更新全攻略）</strong></a>
</p>

---

## ✨ 项目亮点与核心功能

### 1. 流体异型控制岛与双击底部岛屿三幕星轨互换
- **归一化 SVG 异型几何引擎**：基于 `1242×2280` 基准坐标系等比自适应所有主流安卓手机屏幕比例，零错位还原左下角色弧形岛、中央珠光白流体操控岛、右下情绪柔色功能区及角落等宽微笑设置入口。
- **底部异型岛屿双击叙事级镜像互换**：双击**底部三块异型岛屿非按钮区域**（歌词及上方天际区绝不误触双击），即可触发 780ms 连贯叙事动效，在**右手经典布局**与**左手镜像布局**间流畅互换（各控件沿独立二次贝塞尔轨道错峰落位，并自动调换上一曲 / 下一曲槽位）。
- **双通道路径约束气泡动效**：基于 `PathMetric` 严格沿两条弯曲缝隙中心线上升，出口后随机放大飘散并带透明度过渡与戳破消散特效。

### 2. 歌曲情绪分析、长按歌词渐隐切进度与男孩/女孩双 IP 角色系统
- **封面主色提取 + 6 套内置柔和情绪背景**：支持以歌曲内嵌/在线封面作为播放背景并实时提取 HSL 柔和限幅配色；无封面或关闭封面背景时，自动根据曲目情绪切换 6 套高分辨率矢量情绪背景。
- **长按歌词滑动松手切进度 + 音量交叉淡出淡入**：自适应高对比度歌词排版；点击或轻扫歌词不误触任何事件，**仅长按歌词上下滑动并在目标行松手**时触发进度跳转（原地松手自动归位不切进度），且跳转时自动执行**当前音量平滑减弱至 `0` → 跳转目标时间轴 → 从 `0` 平滑渐强恢复正常音量**。
- **男孩 / 女孩双 IP 角色 + 「悲·欢·离·合」60fps 五官连续渐变**：提供同画风**男孩角色**与**女孩角色**可在设置中随时一键切换；双角色均支持颈部关节轻微摇摆、身体 12% 呼吸微动，并结合实时高亮歌词窗口分析**悲 · 欢 · 离 · 合**四象限情绪，驱动眉角、眼眸、泪光、腮红与嘴角无级平滑形变。

### 3. 双击微笑自定义音源搜索、收藏夹与多歌单/多平台自由组合播放列表
- **微笑入口单双击分流**：**单击**角落微笑区进入专业设置中心；**双击**角落微笑区弹出独立的**「享乐 · 自定义音源搜索」**抽屉。
- **搜索独立试听与按需入库**：搜索结果点击播放时由已启用的 JS 自定义音源实时解析多音质直链独立试听（**默认不污染正在播放列表**，且停留在搜索界面不跳出）；可将任意搜到的新歌一键放入**收藏夹、现有曲库歌单或自定义歌单**并自动刷新曲库数量（加入本地曲库且尚未落盘时自动标记 `未下载到本地`，下载完成后自动消退）。
- **播放界面列表自动居中 + 收藏夹及多库自由组合显示**：
  - 每次打开播放界面的「播放列表」，自动将当前正在播放的歌曲**垂直居中定位**于列表可视区正中间；在任何列表页点击播放均**停留在当前列表页**不强跳回主页。
  - 播放列表顶部内置**「多选组合 / 单选切换」快捷胶囊栏**与**「组合曲库」**面板：不仅支持单独显示**收藏夹**（例如显示从搜索新加入收藏夹的歌曲）或某个自定义歌单，还支持**同时勾选多个自定义歌单、收藏夹、多个第三方平台（酷狗/QQ/网易云/汽水/酷我）及本地/NAS 曲库组合去重显示**。

### 4. 商业级无损曲库、零卡顿 NAS 代理与跨重装配置备份恢复
- **首次启动一次性合并授权 & 原生本地扫描**：Android 首次启动一次性合并请求音频曲库读取与通知等运行时权限；双引擎扫描并精准识别 `Hi-Res`、`SQ`、`HQ`、`标准 (SD)`。
- **零卡顿 SMB2/SMB3 流式代理 & 多平台大歌单同步**：后台 Isolate 持久会话 + 24MB LRU 块缓存秒播局域网 NAS 无损母带；支持酷狗码/链接（含数千首大歌单分页）、QQ音乐、网易云、汽水、酷我与本地 `.m3u8/.json`。
- **SAF 跨卸载重装配置备份与恢复**：设置中心内置 `.json` 配置文件导出/导入（基于 Android 原生 Storage Access Framework 系统文件选择器）及剪贴板配置码备份恢复，即使卸载旧版重装新版也能一键完整恢复全部曲库源、NAS 凭证、JS 音源脚本、平台歌单、收藏夹、角色及多库组合状态。

### 5. 系统通知栏常驻媒体播控卡片与状态栏 App 图标
- **启动即显示媒体卡片**：一打开《享乐》即在 Android 系统通知栏及锁屏界面展示原生 `MediaSession` + `MediaStyle` 媒体播放控制卡片（支持圆角专辑封面、歌名、歌手、上一首 / 播放暂停 / 下一首控制键及可拖动进度条），并在顶部状态栏常驻显示《享乐》专属单色矢量图标。
- **双向实时联动**：在通知栏、锁屏媒体卡片或蓝牙/线控耳机上切歌、暂停、拖动进度条时，自动同步刷新 App 播放进度与高亮歌词。

### 6. Gitee 需求反馈自动归档与双源版本更新推送
- **功能开发与问题反馈一键归档**：设置中心新增「反馈需求」模块，支持按功能需求 / Bug 反馈 / 体验优化分类提交，自动采集当前设备必要参数（机型、Android 版本/SDK、CPU ABI、屏幕参数、内存占用与曲库概要）及脱敏后的 App 运行时日志与 Android 进程 Logcat 节选，支持提交前全文预览，一键创建独立 `.md` 文档归档至 Gitee 仓库指定文件夹（默认 `feedback/`）。
- **`version.json` + Gitee Releases 双源更新推送**：设置中心新增「更新推送」模块，启动时可静默检测远端版本并主动弹窗推送；优先解析仓库根目录 `version.json`（完整支持 `versionCode`、`versionName`、`changelog`、`apkUrl`、`directDownload`、`force`、`sha256`），无 `version.json` 时自动回退 Gitee Releases，并支持 Android 端内带进度下载 APK 后通过 `FileProvider` 直接拉起系统安装器。

> 详细操作指南请查阅：[`docs/USER_GUIDE.md`](docs/USER_GUIDE.md)

---

## 🎨 界面参考

<p align="center">
  <img src="docs/ui_preview.png" width="320" alt="享乐播放界面预览" />
</p>

---

## 📋 版本更新记录（Changelog）

### v1.0.0（正式版首次构建）
- **正式版包名与签名规范**：Android `namespace` 与 `applicationId` 统一为 `com.xiangyue.daoyan.music`，采用 RSA-2048 正式签名与精简 `arm64` Release 打包（约 11.7 MB）。
- **系统通知栏媒体播控与状态栏图标**：基于 Android 原生 `MediaSession` + `MediaStyle` 前台媒体服务，一打开软件即在通知栏常驻显示专辑封面、歌名、歌手、上/下一首与播放暂停按钮及可拖动进度条，顶部状态栏同步显示《享乐》专属图标。
- **异型流体界面与双 IP 角色**：归一化 SVG 异型控制岛、双击底部岛屿 780ms 三幕星轨左右手镜像互换、封面柔色提取 + 6 套情绪背景、长按歌词滑动松手渐隐淡出/淡入切进度、男孩/女孩双 IP 角色「悲·欢·离·合」60fps 表情联动。
- **全能无损曲库与多库组合**：首次启动一次性合并权限授权、本地无损识别（Hi-Res/SQ/HQ/SD）、零卡顿 SMB2/SMB3 NAS 流式代理、五大音乐平台歌单导入、双击微笑区自定义 JS 音源独立试听与按需入库、播放列表自动居中及多歌单/多平台/收藏夹自由叠加组合。
- **配置备份恢复与 Gitee 生态**：支持 Android SAF `.json` 文件与剪贴板配置码跨重装恢复；设置中心升级 8 模块网格，内置「反馈需求」（自动附带设备必要参数与脱敏运行日志，写入 Gitee 仓库 `feedback/` 文件夹）与「更新推送」（优先解析 `version.json` 并兼容 Gitee Releases，支持端内下载拉起安装）。
- **完整使用教程文档**：新增 [`docs/USER_GUIDE.md`](docs/USER_GUIDE.md) 覆盖全部交互手势与模块说明。

<details>
<summary>历史开发预览阶段记录（点击展开）</summary>

### 开发迭代记录（Pre-1.0.0）
- **预发布阶段**：完成了包名迁移至 `com.xiangyue.daoyan.music`、播放列表多库自由组合、全新品牌启动图标、双 IP 角色骨骼绑定、长按歌词渐隐切进度、双击区域收敛、SAF 配置备份恢复、Gitee 反馈归档与 `version.json` 更新检测等迭代验证，现已全部整合定版为 **v1.0.0 正式版首次构建**。

</details>

---

## 🔌 自定义在线音源仓库来源与致谢

本项目内置的「自定义音源 → 浏览在线音源库」功能默认引用以下两个社区公开音源目录（均可在 App 设置中自由编辑、新增或替换）：

1. **MusicFree 社区音源聚合站（nairocy）**
   - 源地址：[https://music.nairocy.com/down](https://music.nairocy.com/down)
2. **洛雪音乐（LX Music）优质兼容音源库（77f77）**
   - 源地址：[https://77f77.48364836.xyz/lx/?dir=V120609-%E5%AE%89%E5%8D%936%E5%85%BC%E5%AE%B9%2F%E4%BC%98%E8%B4%A8%2F](https://77f77.48364836.xyz/lx/?dir=V120609-%E5%AE%89%E5%8D%936%E5%85%BC%E5%AE%B9%2F%E4%BC%98%E8%B4%A8%2F)

> **免责声明**：《享乐 (XiangYue)》仅为纯客户端音频播放与个人曲库管理工具，**本项目本身不存储、不提供、不分发任何受版权保护的音频文件或第三方音源脚本**。上述在线音源目录归各自社区维护者所有，仅供个人技术学习与交流测试使用，请尊重音乐版权并支持正版音乐。

---

## 🚀 本地开发与正式打包

### 环境要求
- Flutter SDK `>= 3.24`（本项目开发测试于 Flutter `3.50.4` / Dart `3.14.4`）
- JDK 17 / 21 与 Android SDK

### 运行与测试
```bash
flutter pub get
flutter analyze
flutter test
flutter run
```

### 构建精简 Android Release 安装包（约 11 MB）
```bash
# 如需正式发布签名，请在 android/ 目录下创建 key.properties（已加入 .gitignore，切勿提交私钥）
flutter build apk --release --target-platform android-arm64
```

---

## 📜 开源协议与二次开发署名规范

本项目采用 **[Apache License 2.0](LICENSE)** 开源协议发布。

- **原作者**：[Rebirth-97](https://github.com/Rebirth-97)
- **原始开源仓库**：[https://github.com/Rebirth-97/xiangyue](https://github.com/Rebirth-97/xiangyue)

### ⚠️ 二次开发与分发必须遵守的署名条款
根据 Apache-2.0 协议第 4(c)、4(d) 条及本项目 [`NOTICE`](NOTICE) 文件规定，**任何个人或组织在基于本项目进行二次开发、修改、整合、重新打包或公开发布衍生作品时，必须遵守以下要求**：
1. **完整保留原始版权声明**、[`LICENSE`](LICENSE) 及 [`NOTICE`](NOTICE) 文件；
2. **必须在衍生项目的 `README.md`、开源说明文档或软件「关于」页面中显著注明原作者（[Rebirth-97](https://github.com/Rebirth-97)）并附上本原始仓库链接（[https://github.com/Rebirth-97/xiangyue](https://github.com/Rebirth-97/xiangyue)）**；
3. 不得冒用原项目名义进行侵权或违规商业分发。
