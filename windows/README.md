# Animius for Windows

[下载 Windows 版](https://github.com/kopang0730/Animius/releases?q=windows-v) · [配对说明](../sync/README.md) · [Mac 与 Android](https://github.com/kopang0730/Animius/releases/latest)

## 安装与播放

支持 Windows 10 / 11 x64。下载最新 Windows Release 中的 `Animius-版本-windows-x64-setup.exe`，按提示为当前用户安装。安装向导会检查 WebView2。安装程序没有商业 Authenticode 签名，Windows 可能提示未知发布者。可用 PowerShell 的 `Get-FileHash` 对照发布页的 `SHA256SUMS.txt`。自动更新会使用应用内置公钥独立验证安装包。

- 按 Ctrl+F 搜索。分类默认选日本，可组合地区、年份和题材。本机记住筛选条件，首页和排期展示站点原有推荐。支持粘贴五个站点的 HTTPS 番剧详情链接。
- Silisili 和 AGE 动漫支持在线搜索与原生播放。GiriGiri 在日本动漫分类中逐页匹配，支持公开播放线路。AnimeX 与青空次元使用内置网页，保留外部浏览器入口，青空次元的筛选范围是原站首页。
- 第一次播放从 [mpv Windows 构建](https://github.com/shinchiro/mpv-winbuild-cmake/releases/tag/20261210) 下载约 33 MB。应用检查压缩包、播放器和 DLL 的摘要，只保存通过校验的运行文件。访问 GitHub 失败时可重试或使用「原站」。mpv 在单独的窗口中播放，双击或按 F 全屏，空格暂停，Esc 退出全屏，左右方向键定位。静置时隐藏控件。播放期间关闭主窗口会将它最小化，以便保存进度。
- 在详情中选择线路、剧集与倍速。「弹幕」可导入本集的 B 站格式 XML。切换剧集时清除已选弹幕。
- 下载支持允许离线保存的 MP4 和普通未加密 TS 点播 HLS。每次下载一集，请保持应用运行。下载后在「离线下载」中播放、打开目录或删除。首次离线使用前需要在线完成播放器初始化。
- 本机资料库和下载目录位于 `%LOCALAPPDATA%\com.kopang0730.animius`。配对码单独保存在 Windows 凭据管理器。关闭同步不会移除本机记录。

## 三端接着看

原 Mac 打开「跨端同步」复制配对码。在 Windows 的「跨端同步」粘贴，核对服务地址后点「验证并合并」。Android 同步版在播放记录中点云朵，用同一个配对码。请勿在公开场合分享配对码。已有配对码无需重新部署服务。

1.5.0 起三端同步 Silisili、AGE、GiriGiri、AnimeX 和青空次元的收藏、集数和播放进度。按最后观看时间合并，倒退进度也能同步。删除历史、取消收藏都会同步。下载文件只保留在原设备。原站可能需要登录。内置网页会尝试恢复和记录本集的播放时间。跨域播放器或外部浏览器无法读取时间时，在详情页选中本集，点「记进度」填写分钟和秒。换设备前暂停并点击「立即同步」，等出现新的同步时间。新设备在「观看历史」打开对应作品，确认剧集后点「继续观看」。

## 开发与验证

在 Windows 安装 Rust stable 的 MSVC 工具链、Visual Studio C++ Build Tools、WebView2 和 Node.js 24，在 `windows/` 下执行以下命令。

```powershell
npm ci
npm test
npm run build
cargo test --manifest-path src-tauri/Cargo.toml --locked
npm run tauri dev
npm run tauri build -- --bundles nsis
```

- `npm run smoke` 使用 Playwright 对编译后的界面和模拟调用接口做回归测试。可设置 `CHROME` 指向 Chrome 可执行文件，或预先安装 Playwright Chromium。
- `node tests/worker.mjs` 使用 OpenSSL 3、Node.js 24 和临时 HTTPS 服务，验证 Windows 同步客户端与仓库 Worker 的读写、冲突重试和离线下载。可设置 `OPENSSL`。服务仅在回环地址运行，数据在内存中。
- `cargo test --manifest-path src-tauri/Cargo.toml --test sources -- --ignored --nocapture` 验证五站公开页面和播放地址，仅获取元数据。第三方内容可能随时间变化。
- `tests/interop` 的 Swift 和 Kotlin 测试入口与各自真实同步模块一起编译，`cargo build --manifest-path src-tauri/Cargo.toml --example interop` 构建 Windows 协议测试程序。运行 `python3 tests/interop/check.py <Swift程序> <Rust程序> <含PeerKt和序列化依赖的类路径>`，在进程间传递临时加密资料库。

## 标签发版

将已审查的变更合入 main，选择一个尚未使用且递增的三段版本。例如发布下一个补丁时执行以下命令。

```sh
git tag windows-v1.4.1
git push origin windows-v1.4.1
```

[Windows client 工作流](../.github/workflows/windows-release.yml) 在 main 推送相关代码时只做测试和构建。版本标签覆盖安装包版本，只有属于 main 历史的 `windows-v*` 标签可进入签名和发布任务。常规测试包括保存收藏、Windows 凭据读写、静音样片播放、签名拒绝、安装、启动、覆盖安装和数据保留。每个版本发布安装文件、分离签名和 SHA-256 清单，保留 Mac 与 Android 的 GitHub Latest 标记。

签名任务从仅允许 Windows 版本标签使用的 `windows-release` 环境读取 `WINDOWS_UPDATE_SEED`，它对应 `src-tauri/update.pub`。构建与发布任务不读取私钥。不要更换这对密钥，否则旧客户端不能验证新安装包。

客户端启动和每 6 小时检查稳定版，跳过草稿、预发布、其他平台、缺件和旧版本。后台下载后验证版本和安装包签名。用户确认时再次验签，调用安装程序并在完成后重新启动。在 Actions 中手动运行 Windows client 并勾选 `check_live` 可在临时环境验证公开版本的自动下载、取消、确认安装、重启与收藏保留。该测试不上传临时低版本。
