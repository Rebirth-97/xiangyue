<p align="center">
  <img src="docs/app_icon.png" width="112" height="112" alt="享乐 XiangYue Icon" />
</p>

<h1 align="center">享乐 · XiangYue Music</h1>

<p align="center">
  <strong>享乐（<code>xiǎng yuè</code>）—— 享受音乐</strong><br/>
  一款基于 Flutter 构建的高颜值异型流体界面、无损音频直出与实时情绪感知音乐播放器
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Flutter-3.50+-02569B?logo=flutter&logoColor=white" alt="Flutter" />
  <img src="https://img.shields.io/badge/Platform-Android%20%7C%20Web-26BE63" alt="Platform" />
  <img src="https://img.shields.io/badge/License-Apache--2.0-blue" alt="License" />
</p>

---

## ✨ 项目亮点与核心功能

### 1. 流体异型控制岛与双击叙事级镜像互换
- **归一化 SVG 异型几何引擎**：基于 `1242×2280` 基准坐标系等比自适应所有主流安卓手机屏幕比例，零错位还原左下角色弧形岛、中央珠光白流体操控岛、右下情绪柔色功能区及角落等宽微笑设置入口。
- **双击非按钮区三幕星轨互换**：双击播放界面任意非按钮区域，即可触发 780ms 连贯叙事动效，在**右手经典布局**与**左手镜像布局**间流畅互换（各控件沿独立二次贝塞尔轨道错峰落位，并自动调换上一曲 / 下一曲槽位）。
- **双通道路径约束气泡动效**：基于 `PathMetric` 严格沿两条弯曲缝隙中心线上升，出口后随机放大飘散并带戳破消散特效，自动限制重叠数量且启动零冷场大气泡。

### 2. 歌曲情绪分析、封面动态柔色与 IP 角色「悲·欢·离·合」表情系统
- **封面主色提取 + 6 套内置柔和情绪背景**：支持以歌曲内嵌/在线封面作为播放背景并实时提取 HSL 柔和限幅配色；无封面或关闭封面背景时，自动根据曲目情绪切换 6 套高分辨率矢量情绪背景（治愈晴空 / 元气暖阳 / 温柔樱霞 / 静谧雨夜 / 极光律动 / 空灵星云）。
- **自适应高对比歌词排版**：自动采样封面中上部亮度与方差，复杂/彩色封面呈现纯白高亮与珠白邻行双重阴影层次，极浅纯白封面自动切深墨蓝字色；支持**按住歌词上下丝滑拖动跳转进度**与实时时间标尺预览。
- **IP 角色颈部分节微摇 + 五官连续渐变**：仅头部围绕颈部关节轻微摇摆、身体极微呼吸跟随；结合当前高亮歌词窗口实时分析**悲 · 欢 · 离 · 合**四象限情绪，驱动眉角、眼眸、泪光、腮红与嘴角以 60fps 阻尼平滑渐变。

### 3. 商业级无损本地曲库、NAS 局域网与多平台歌单生态
- **Android 11–16 原生本地扫描引擎**：集成运行时 `READ_MEDIA_AUDIO` / `READ_EXTERNAL_STORAGE` 权限申请、`MediaStore` + 文件系统双引擎扫描与内嵌封面提取；自动解析 FLAC 位深/采样率、WAV、DSD、MP3 码率，精准区分并自动切换显示 `Hi-Res`、`SQ`、`HQ`、`标准 (SD)`。
- **零卡顿 NAS / 远程曲库**：独立后台 Isolate 运行 SMB2/SMB3 本地流式代理（持久会话池 + 双句柄并发读取 + 24MB LRU 块缓存），同时支持 WebDAV 与 Navidrome/Subsonic。
- **多平台歌单导入与自定义 JS 音源引擎**：支持酷狗码/链接（含数千首大歌单分页与实时进度）、QQ音乐、网易云音乐、汽水音乐、酷我音乐及本地 `.m3u8/.json`；内置无头 V8 JS 运行时兼容洛雪（LX Music）与 MusicFree `.js` 音源插件，支持双语 LRC 歌词在线适配与无损音频 + `.lrc` 同步离线下载。

---

## 🎨 界面参考

<p align="center">
  <img src="docs/ui_preview.jpg" width="320" alt="享乐播放界面预览" />
</p>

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
