# 侧边钢琴与音源替换

## 产品行为

- 听音底部操作区从左到右为钢琴小开关、原录音记录/最近录音/回放区域、录音控制。
- 默认关闭；显示开关存入 SQLite `app_settings.reference_piano_visible_v1`，不升级数据库。
- 开启后左侧 64dp 为竖向黑白键，替代原 48dp 音名栏。关闭后恢复原画布音名栏。
- 琴键、网格、音高曲线使用 `PitchViewport` 的同一个半音中心计算（保留原有 `+0.5`）。
- 钢琴展开后可在时间轴下方切换「单音」「大三和弦」「小三和弦」。和弦模式下，一指按键即可弹出以该音为根音的三和弦，并点亮琴键区内的组成音。最高音区把超出 C8 的组成音下移一个八度，保留手指按下的音。页面新建时默认单音。
- 按下立即起音，按住时采样自然衰减。滑到新键时立即触发新音，松开的旧音用约 25 毫秒淡出。多指仍可同时触发琴键或和弦，共同音等最后一根手指不再按住它时才淡出。
- 无录音数据时也可以在曲线区域上下拖动、双指缩放来浏览琴键；键盘区域的触摸不会拖动画布。
- 播放覆盖 MIDI 21–108（A0–C8）。钢琴展开时画布允许浏览到 A0/C8，麦克风识别范围沿用原设置。
- 参考音跟随听音的 A4 438–442Hz 设置，不改变真实录音数据。外放钢琴仍可能被麦克风录到。
- 手指离开键盘区域或触摸取消时结束该手指当前按键。收起键盘、切换页面或切后台时结束所有按键。返回后可重新按键。
- 长按钢琴开关进入开源许可页，可查看当前音源的署名、来源、修改和完整许可。

## 当前音源及体积

采用 Alexander Holm 的 Salamander Grand Piano，取自 Tone.js 的采样分发：

- 固定源版本：`Tonejs/audio` commit `efd8296360f9526e379bfbe5c1698ff54d6a1d34`。
- 来源：https://github.com/Tonejs/audio/tree/efd8296360f9526e379bfbe5c1698ff54d6a1d34/salamander
- 原作者与原始音源：https://archive.org/details/SalamanderGrandPianoV3
- 许可：CC BY 3.0，须保留署名、来源、许可链接和修改说明。`SOURCE.txt` 保留分发方原始说明；它的标题仍写 V2，更新记录包括 V3，因此不要把这份分发包描述成已单独核实的完整 V3 原库。
- 只取 30 个根音采样（A0，然后 C/D♯/F♯/A 各组及 C8），相邻键选择最近根音，通常只变速一个半音。
- 处理为单声道、32kHz、2.8 秒、尾部 0.45 秒淡出、Ogg Vorbis q2；不添加混响或全套钢琴演奏引擎，不逐键峰值归一化以保留原始相对音量。
- 当前整套 `assets/audio/reference_piano/` 为约 0.504 MiB（含配置、原始说明和许可），素材预算 1 MiB；自动测试会检查该上限。
- 30 个采样解码约 5.13 MiB PCM，首次展开时异步预载；关闭时停止声音，后续展开复用；Activity 销毁时释放。打包压缩体积小不等于运行时内存同样小。
- `frequencyHz` 来自处理后采样基频测量。原钢琴有伸展调律，不能直接把文件名对应的十二平均律频率当成采样实测频率，尤其最低和最高音。
- 低音（200Hz 以下）用谐波周期/YIN 估计，避免基频较弱时把房间噪声当成基频；中高音用频谱峰插值。90 次离线渲染（88 键及 A4=438/442Hz）实测最大误差约 0.854 音分，验收上限为 3 音分。

## 架构：后续换音源不改琴键界面

| 层 | 文件 | 职责 |
|---|---|---|
| 数据 | `assets/audio/reference_piano/bank.json` | 音源名称、署名、许可路径、根音与采样文件及实测基频 |
| 模型 | `lib/models/piano_sound_bank.dart` | 验证配置、最近采样选择、按目标音与 A4 计算变速率 |
| 服务 | `lib/services/reference_piano_service.dart` | 读取配置、注册许可、加载与播放、取消过期音符 |
| 状态 | `lib/controllers/reference_piano_controller.dart` | 显示开关、加载状态、错误重试、持久化 |
| 界面 | `lib/screens/pitch_trace/side_piano.dart` | 绘制、触摸、三和弦音组和高亮 |
| 坐标 | `lib/screens/pitch_trace/pitch_viewport.dart` | 与曲线共用的纵坐标规则 |
| Android | `ReferencePianoPlayer.kt` | 通用 SoundPool 加载、播放、短淡出、停止和释放 |

原生 channel `flute_practice/reference_piano` 提供 `load(samples: List<String>)`、`changeNotes(pressed, released, gain)`、`stopAll()` 和 `release()`。Flutter 将同一次触摸变更的起音与松键放在同一条命令里。`pressed` 包含每个音的 `midi`、`asset` 和 `rate`，`released` 是 MIDI 编号列表。同采样的不同音使用独立播放流。Android 最多分配 32 路给按住的音和淡出的尾音，优先保留按住的音。重新按下同一音使用独立的播放流，旧音按原计划淡出。加载成功后启用琴键，失败或超时可收起再展开重试。

## 更换步骤（包括备用 Upright Piano KW）

1. 选定允许随软件分发和修改的采样，并保存其许可。备用 KW 来源：https://freepats.zenvoid.org/Piano/acoustic-grand-piano.html ，该页将 Upright Piano KW 标为 CC0。
2. 将需要的采样放入 `assets/audio/reference_piano/samples/`。可以用 OGG、WAV 等 Android 支持的音频，不要求使用原文件名，也不要求恰好 30 个或 88 个文件。**不要把 SFZ/SF2 文件直接当作音频加载**；先整理/渲染其采样。
3. 修改 `bank.json`，保留 `version: 1`。样例：

   ```json
   {
     "version": 1,
     "id": "my-new-piano-v1",
     "name": "新钢琴音源名称",
     "attribution": "作者、来源链接、许可及处理说明",
     "licenseAsset": "assets/audio/reference_piano/LICENSE.txt",
     "samples": [
       {
         "midi": 69,
         "frequencyHz": 440.0,
         "asset": "assets/audio/reference_piano/samples/A4.wav"
       }
     ]
   }
   ```

   上例仅展示一个条目的字段，实际必须提供足够的根音覆盖整个 88 键；模型会验证 A4=438/442Hz 时所有琴键的播放速率均在 SoundPool 的 0.5–2.0 范围内。推荐采样间隔不超过三个半音。`frequencyHz` 应是该采样的实际基频，而非目标参考频率。

4. 更新 `LICENSE.txt`、`SOURCE.txt` 和 `attribution`；许可页自动读取这些数据，不必改界面或原生播放器。换成 CC0 后也保留来源记录。
5. 删除不再使用的旧音源文件，防止旧、新音源一起打包。如果增加子目录，修改 `pubspec.yaml` 的 assets 声明；沿用现有目录则不用修改。
6. 检查采样长度：SoundPool 每条声音解码后上限约 1MB，超出会截断。按采样率 × 秒数 × 声道数 × 2 字节估算 16-bit PCM；压成小 OGG 文件不能绕过此上限。
7. 检查音高、音量、起音延迟、尾音是否突断、相邻采样接缝及深浅主题琴键。运行下列检查并重新构建 APK。

## 重建与验证

在项目根目录执行：

```powershell
# 仅开发时使用，不会打包 Python、NumPy、FFmpeg 或源音频进 APK。
python -m pip install --target build/piano_tools numpy
python tools/prepare_reference_piano.py
python tools/verify_reference_piano.py

dart format lib
flutter analyze
flutter test
flutter build apk --debug
flutter build apk --release
```

`prepare_reference_piano.py` 是**当前 Salamander 的制作脚本**，固定来源、下载缓存与源文件 SHA-256、处理参数和基频测量；换音源时需要按新来源调整该制作脚本，但运行时的琴键界面/播放模块不用修改。原始下载、处理报告与离线渲染都留在被忽略的 `build/`。`verify_reference_piano.py` 根据实际配置，离线渲染全部 88 键及 A4=438/442Hz，检查基频误差；它不代表手机扬声器/蓝牙播放实测。

测试覆盖音源体积、88 键和 A4 范围、替换音源、加载与播放重试、异步松键、短按事件顺序、黑白键滑奏、单指三和弦、共享音与模式切换、同键多指、触摸取消及禁用清理，以及 320dp 小屏的深浅主题和录音区布局。

小屏渲染预览位于 `build/piano_preview_light.png`、`build/piano_preview_dark.png`。这是本地 Flutter widget 渲染；本次不连接或操作用户手机。

## 首版音源交付验证（2026-11-30）

- 静态分析无问题，全量 108 项测试通过；Debug / Release 均构建成功。
- 两份 APK 的配置和 30 个采样均与当前文件逐字节匹配；Release 正式签名验证通过。
- 音源文件共 528,665 字节；Release 中压缩占用 511,511 字节。Release APK 总体 57,472,970 字节，相比本轮开始时增加 1,452,597 字节（约 1.39 MiB）。
- 全部 88 键及 A4 两端设置离线校验通过，最大误差 0.854 音分；实际手机输出音色、触摸到出声的延迟未实测。
- 校验报告：`build/piano_validation/report.json`、`build/piano_validation/apk-report.json`；全量测试日志：`build/piano_tests_latest.log`。
