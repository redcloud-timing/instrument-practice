# 练琴乐时

面向长笛和其他乐器学习者的 Android 练习工具。用节拍器练节奏，用听音查看音高轨迹，再把练习计时、笔记和录音报告留作回顾。

## 下载安装

打开 [GitHub Releases](https://github.com/redcloud-timing/instrument-practice/releases/latest)，下载正式签名的 [app-release.apk](https://github.com/redcloud-timing/instrument-practice/releases/latest/download/app-release.apk)。支持 Android 7.0（API 24）及以上。

> 从 v1.0.2 或更早的 GitHub 安装包切换时，新版会作为独立应用安装。旧版里的练习记录、笔记和录音不会自动迁移，可保留旧应用以便查阅。

## 功能

- 用**练习记录**计时并保存笔记，从日历回看历史，设置每日必读。
- 在**练习清单**保存单个练习项目，把项目添加到今天的首页或指定日期。用日历查看历史安排，也可按项目计时、录音、查看报告。
- **节拍**支持调整 BPM、每小节拍数、重音和细分，也可以使用 TAP 测速、预设、音色和震动。
- 用**听音**实时查看音高轨迹、录音、回放，或配合侧边钢琴听参考音。录音报告覆盖整段时间轴，标出可以判定音高、音高不明确和音量过低的时段。
- 在**乐谱库**导入 PDF 或图片乐谱，按栏目整理并添加备注。
- 用**AI**结合所选笔记和录音报告摘要提问、填写单个练习项目，或分析当天的练习记录并自动安排次日项目。内置 DeepSeek 和 MiMo 预设，也可配置兼容 Chat Completions 的 HTTPS API。
- 在**外观**中选择浅色、深色或跟随系统，并调整主题、颜色、字体和字号。

练习记录、录音和报告分析保存在设备上。AI 是可选功能，可在「首页 → 更多 → AI 设置」填写自己的 API Key。聊天发送所选的文本资料，今日记录的 AI 整理会发送笔记和当天相关的报告摘要。原始录音留在设备上。

## 本地开发

使用 [Flutter SDK](https://docs.flutter.dev/install)、Android SDK 和 JDK 17。先运行 `flutter doctor` 检查环境，再在 Android 设备或模拟器上运行。

```sh
git clone https://github.com/redcloud-timing/instrument-practice.git
cd instrument-practice
flutter pub get
flutter run
```

提交改动前可运行 `flutter analyze` 和 `flutter test`。欢迎通过 [Issues](https://github.com/redcloud-timing/instrument-practice/issues) 反馈问题，或 Fork 后提交 Pull Request。

## 许可证

项目源码采用 [MIT 许可证](LICENSE)。侧边钢琴使用 Alexander Holm 的 Salamander Grand Piano 采样，按 [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/) 分发。音源来源、修改说明和署名见[参考钢琴文档](DOCS/REFERENCE_PIANO.md)。
