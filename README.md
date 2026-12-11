# 练琴乐时

练琴乐时是一款面向长笛和其他乐器学习者的 Android 练习工具。用练习清单安排今天的内容，用节拍器从慢速逐步提速，再用录音和音高轨迹回听具体乐句。

## 下载安装

当前版本为 **v1.0.6**，支持 **Android 7.0（API 24）及以上**。下载 APK 后，在 Android 上打开文件并按系统提示安装。 [下载正式签名 APK](https://github.com/redcloud-timing/instrument-practice/releases/latest/download/app-release.apk) · [查看版本记录](https://github.com/redcloud-timing/instrument-practice/releases)

- **v1.0.3 及以上的 GitHub 正式版**一般可直接覆盖升级，保留设备上的练习记录、笔记和录音。
- **v1.0.2 及更早的 GitHub 版本**使用旧应用 ID。新版会与旧版并存，旧数据仍可在原应用内查看。

## 四个主要页面

### 首页

开始计时，点「结束记录」后自动保存并更新今日练习时长。可以把音阶、长音和曲目难点存为可复用的练习项目，添加到今天或指定日期。项目可单独计时、录音和查看报告。练习笔记与历史时长可从日历回看，常用提醒可放在「每日必读」。

### 节拍

点 BPM 数字可输入速度或用 TAP 测速，也可设置「阶梯升速」，按指定的小节间隔逐步提高 BPM，达到目标后保持该速度。每拍可独立设置重音与细分，还可保存预设、切换音色和开启震动。播放中调整速度会从下一主拍生效，锁屏后可继续播放。

### 乐谱

从设备批量导入 PDF 和图片乐谱，按自定义栏目整理，也可按标题和笔记搜索。图片可在应用内缩放查看，PDF 可交给选定的系统阅读器打开。

### 听音

- **实时音高与参考钢琴**。吹奏时查看音名、频率和音高轨迹，可调整参考音 A4 与检测音域。侧边钢琴支持滑奏，切换到大三和弦或小三和弦后，按一个根音即可听到三个音。
- **录音与导入**。支持锁屏录音，也可在「录音记录 → 导入录音」选择已有音频。录音可写备注、批量删除、分享或另存为 WAV。
- **整曲报告与循环回听**。报告保留原录音的时间轴。导入双声道音频时保留左右声道，并尝试追踪带伴奏录音中的长笛音高，报告首页可查看整曲轨迹。点曲线可跳到对应位置，再放大细看或循环回听。弱奏与伴奏重叠时可能出现识别偏差。 [录音报告与分析说明](DOCS/RECORDING_REPORT.md)

## 可选的 AI 与外观设置

在「首页 → AI → 右上角设置」可填写自己的 API Key。支持 DeepSeek、MiMo 预设和兼容 Chat Completions 的 HTTPS API。可以结合选定的笔记和录音报告摘要提问、填写单个练习项目，或根据当天记录生成次日安排。AI 请求会向所配置的服务发送相应的文本资料，原始录音与音高分析留在设备上。

首页的「外观设置」支持浅色、深色和跟随系统，可自定义主题、颜色、字体及字号。

## 本地开发

准备 Flutter SDK、Android SDK 和 JDK 17，先用 `flutter doctor` 检查环境。 [Flutter 安装指南](https://docs.flutter.dev/install)

```sh
git clone https://github.com/redcloud-timing/instrument-practice.git
cd instrument-practice
flutter pub get
flutter run
```

项目可用 `flutter analyze` 做静态检查，并用 `flutter test` 运行测试。 [反馈问题](https://github.com/redcloud-timing/instrument-practice/issues)

## 许可证

项目源码采用 MIT 许可证。侧边钢琴使用 Alexander Holm 的 Salamander Grand Piano 采样，按 CC BY 3.0 分发。 [MIT 许可证](LICENSE) · [采样来源、修改说明与署名](DOCS/REFERENCE_PIANO.md) · [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/)
