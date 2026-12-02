# GuitarTuner

离线 iPhone 吉他调音器与节拍器，使用 SwiftUI、AVFoundation 和随工程附带的 KISS FFT。最低系统为 iOS 17。启动入口位于 `GuitarTuner.xcodeproj`。

## 在 Xcode 运行

1. 解压源码，双击 `GuitarTuner.xcodeproj`，选择 **GuitarTuner** scheme。工程已包含所有源文件、音色生成器和图标。
2. 在 **GuitarTuner target → Signing & Capabilities** 选择自己的 Team。如果示例 Bundle Identifier 已被占用，将其改成自己的唯一值。
3. 将 iPhone 解锁并连接 Mac。在 Xcode 的 **Window → Devices and Simulators** 确认配对后，在顶部选中该 iPhone 并按 **⌘R**。iPhone 首次用于开发时，依系统提示信任电脑并开启开发者模式。
4. 点「开始调音」授予麦克风权限。调音用真琴单根空弦测试，节拍器可以单独启动。

此工程按 Xcode 16.2 可读取的工程格式创建。指定的 iPhone 18 Pro / iOS 27.0.1 仍需要在你的 Mac 上实际配对和签名。若 Xcode 报设备支持或磁盘映像错误，先核对 Xcode 显示的设备状态和系统要求。Mac 上 Xcode 位于「下载」目录时，直接从 Xcode 打开工程即可。

如要先校验模拟器构建，在解压后的目录运行（适用于你此前的 Xcode 安装位置）：

```sh
DEVELOPER_DIR="$HOME/Downloads/Xcode.app/Contents/Developer" xcodebuild \
  -project GuitarTuner.xcodeproj -scheme GuitarTuner \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

## 两个页面

- **调音器**以 A4 = 440 Hz 为基准，支持 E2、A2、D3、G3、B3、E4。默认自动识弦，点弦号即可锁定。偏低提示调紧，偏高提示调松。稳定落在 ±5 音分内约 300 毫秒后显示「已调准」。嘈杂、声音过弱或几根弦同时响时，请分别重拨。麦克风数据仅在内存中处理。
- **节拍器**支持 20–200 BPM、2/4、3/4、4/4、6/8，以及木块、鼓棒、电子滴答三种音色。6/8 的一拍是一个附点四分音符，三次细分，每小节两大拍。第一下为强拍，第四下为次强拍。播放时速度和音色从下一大拍应用，拍号从下一小节应用。每次启动从强拍开始。
- BPM、拍号和音色保存在本机。切换工具、应用进入后台、来电或音频输出设备切换会暂停，回到应用后可手动继续。

## 实现与验证

`DSP/Tuner.c` 通过 KISS FFT 计算归一化自相关，峰值插值后匹配标准弦，并做门限、平滑和稳定时间判断。音频输入与分析通过单生产者／单消费者缓冲区衔接。`DSP/BeatClock.c` 在采样时钟上生成节拍，预计算音色，实时回调只填充缓冲区。SwiftUI 只读取拍点，无需由界面定时器触发发声。

评审时考虑过 AudioKit 的 PitchTap。本版将开源 KISS FFT 131.1.0 直接纳入源码，便于离线构建和在非 Apple 平台对同一套 DSP 做回归测试。BSD-3-Clause 许可和来源见 `Vendor/KissFFT` 与 `Resources/ThirdPartyNotices.txt`。

```sh
sh Tests/run.sh
```

上述命令在具备 C 编译器的 Mac 或 Linux 上运行生产用 DSP。覆盖六根弦、三种采样率、标准音与 ±20 音分、强泛音、静音、噪声、双音、手动锁弦，以及各拍号的五分钟离线渲染、重音和播放中换速换拍。验收实机时，优先检查低 E 与高 E、手机外放与耳机下的听感、来电中断，以及麦克风拒绝后从系统设置恢复。

本次离线回归中，54 组已知音高的合成拨弦测试最大误差为 0.136 音分。另将 [Meta Open Sound](https://github.com/facebookincubator/Meta-open-sound) 的钢弦和尼龙弦六个空弦录音（Vel01）输入同一检测器，在每个录音 0.20–1.00 秒的窗口内核对弦号，12 段均匹配。节拍的 13 组五分钟离线渲染核对了实际声音起点和数量。以上为输入数据与音频渲染测试；Xcode 编译、扬声器输出、麦克风采集和真机安装仍待在 Mac 上验证。

## GitHub Actions 导出 IPA

提交到 `main` 后，`iOS build and IPA` 会运行音频回归并构建 iPhone 版本。在对应运行的 **Artifacts** 下载 `GuitarTuner-unsigned`，内含用于后续签名的 IPA。安装到 iPhone 需要已签名的版本。

要导出可安装的包，请在 Apple Developer 后台创建 **Ad Hoc provisioning profile**，选中目标 iPhone 与用于签名的 Apple Distribution 证书。在仓库 **Settings → Secrets and variables → Actions** 添加以下 Repository secrets。

| Secret | 值 |
| --- | --- |
| `IOS_CERTIFICATE_BASE64` | 含私钥的 Apple Distribution `.p12` 的 Base64 |
| `IOS_CERTIFICATE_PASSWORD` | 导出 `.p12` 时设置的密码 |
| `IOS_PROVISIONING_PROFILE_BASE64` | Ad Hoc `.mobileprovision` 的 Base64。流水线从中读取 Team ID 和 Bundle ID |
| `IOS_ARTIFACT_PASSPHRASE` | 自行生成并保存的独立长密码，用于加密公开仓库中的签名产物 |

在 Mac 上用 `base64 -i certificate.p12 | pbcopy` 和 `base64 -i GuitarTuner.mobileprovision | pbcopy` 分别复制两项 Base64 到对应 Secret。证书和描述文件应对应同一个 Apple Developer 团队。

在 **Actions → iOS build and IPA → Run workflow** 选 `main`，勾选 **Export an Apple-signed IPA for registered iPhones**。下载 `GuitarTuner-signed` 后解压 GitHub 附带的 ZIP，用 GnuPG 解密并输入你保存的密码。

```sh
gpg --output GuitarTuner.ipa --decrypt GuitarTuner.ipa.gpg
```

将解密后的 `GuitarTuner.ipa` 通过 Mac 的 Apple Configurator 安装到描述文件中已注册的 iPhone。由于仓库公开，签名 IPA 经过加密后才作为产物上传，避免公开其中的设备标识。若只使用免费 Personal Team，可按前面的 Xcode 真机步骤安装。
