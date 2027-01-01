# 发布 Mac 与 Android 同步版

## 用标签发布

在主分支推送准备好的代码，确认 [Android CI](https://github.com/kopang0730/Animius/actions/workflows/android_ci.yml) 通过。想在正式发布前试打包，可手动运行 [Release Animius](https://github.com/kopang0730/Animius/actions/workflows/macos-release.yml)，手动运行只检查和构建。

在仓库根目录对已推送到 main 的提交打标签。下例假定已发布 1.3.1。

```sh
git push origin HEAD:refs/tags/macos-v1.3.2
```

工作流会把标签版本写入两个安装包。版本号是三段数字，每段 0 至 99，必须高于已有 Mac 正式版。保留 `v*` 给旧版 Android 工作流。只推 main 不发布。

- 编译任务不接触发行密钥。签名任务使用仅限 `macos-v*` 标签的 GitHub Environments。Mac 使用 `macos-release` 中的 `ANIMIUS_SIGNING_KEY`，是现有 Sparkle 签名种子的 Base64。Android 使用 `android-companion` 中的 `ANDROID_SIGNING_STORE` 和 `ANDROID_STORE_PASSWORD`，签名别名为 `animius-companion`。请离线保管原密钥和恢复材料。
- Mac 在 Apple 芯片运行器上打包、验证代码签名并测试升级回滚。独立签名任务用 Node.js 标准 Ed25519 签署 ZIP，按客户端信任的公钥验签。Android 同步版单独编译，用 apksigner 签名并核对证书指纹、包名和版本。
- 发布任务核对标签指向、四个附件和 GitHub 返回的摘要，确认无误后才公开草稿。已有正式版不会被覆盖。上传中断时可在 Actions 重跑失败任务，保留同一提交的草稿。需要修复已发布版本时请使用更高的版本号。
- 如果 GitHub 明确报告没有分配到 Mac 运行器，且 Android 已经签名成功，独立的「Retry unavailable Mac runner」会尝试重新排队。最多重试两次。它只读取运行记录和标签状态，没有密钥，不下载或执行构建产物。编译或测试失败、用户取消、标签移动和已有发布都不会触发此重试。
- 不要向不受信任的人员授予仓库写入或发版权限。修改受信任的工作流或标签规则也会影响签名权限。Apple Developer ID 和公证仍需另行配置。
- 仓库分叉不会继承任何 Secret。其他维护者必须替换应用公钥、工作流公钥和 Android 证书指纹，并配置自己的 GitHub Environments。

## 本地手动打包 Mac 的备用步骤

1. 在准备发版的 Mac 上，将要发布的源码提交到自己的仓库并确认版本号高于已有正式版。下文用 1.3.2 举例。安装了 1.0 的用户需要先手动安装 1.1 或之后的版本，才有应用内更新功能。
2. 打开终端进入仓库的 `macos` 目录，运行以下命令。脚本只在本机准备文件，不会提交代码、推送标签或发布版本。

   ```sh
   swift run -c release AnimiusCheck --github --filters --providers --comments
   Scripts/release.sh 1.3.2
   ```

3. 如系统提示 `sign_update` 要求访问钥匙串，核对是当前正在运行的发版工具及对应的 Animius 签名项，在系统对话框内授权。看到脚本末尾的 `Verified` 表示更新签名与应用内公钥匹配。打包或签名失败时不要发布残缺文件。重试可以用新目录，例如 `Scripts/release.sh 1.3.2 "$PWD/dist/1.3.2-retry"`。
4. 前往 [新建 GitHub Release](https://github.com/kopang0730/Animius/releases/new)，将目标选为这次构建所用的提交，使用标签 `macos-v1.3.2`。把以下三个文件从 `dist/1.3.2/` 原样上传，确认上传完成后发布为正式版。不要勾选预发布。

   | 附件 | 用途 |
   | --- | --- |
   | `Animius-1.3.2-arm64.zip` | 应用内下载 |
   | `Animius-1.3.2-arm64.zip.sig` | 校验 ZIP 的发布签名 |
   | `Animius-1.3.2-arm64.dmg` | 首次安装与手动升级 |

5. 从可写目录打开上一版，点击侧栏「检查更新」。先选「稍后」确认应用保持原版，再点击侧栏的版本提示，选「安装并重启」。检查新版本号、收藏和续播是否正常。测试通过后再向用户推荐。

## GitHub Apple 芯片运行器不可用时

仅当标准运行器持续无法分配时，仓库所有者可以使用本机打包的备用方式。正常的轻量标签仍由 GitHub 从头编译。请在干净的、已推送到 main 的提交上操作，使用当前标签版本运行本地构建和更新测试，检查 ZIP、签名和 DMG，确认 DMG 内的应用与 ZIP 一致。以下命令在仓库根目录运行，示例版本号和 dir 需对应实际产物。

```sh
version=1.3.2
tag="macos-v$version"
dir="macos/dist/$version"
base="$dir/Animius-$version-arm64"
gh release create "$tag" --draft --target "$(git rev-parse HEAD)" --title "Animius $version" --notes "待校验" "$base.zip" "$base.zip.sig" "$base.dmg"
git tag -a "$tag" -m "Mac-Backup: $(shasum -a 256 "$base.zip" | cut -d' ' -f1) $(shasum -a 256 "$base.dmg" | cut -d' ' -f1)"
git push origin "refs/tags/$tag"
```

工作流核对带注释标签中的两个摘要、发起者、目标提交、草稿附件和原公钥签名。通过后分别重新签署 Mac 更新包、从源码构建并签署 Android，再检查全部发布附件。不要手工改动草稿中的安装包。

## Android 模拟器验证

在 [Android sync emulator](https://github.com/kopang0730/Animius/actions/workflows/android-sync-check.yml) 手动运行，留空输入可在 Android 13 上检查同步记录写入、回退和删除。正式版签名任务完成后，也可以填入该次 Release Animius 运行编号。该模式验证该次构建的签名证书，安装 APK 并点击至配对页面，不读取任何真实配对码。

## 版本识别

- 应用读取 [公开 Release 列表](https://api.github.com/repos/kopang0730/Animius/releases?per_page=50) 的前 50 项，比较三段十进制版本号。接受 `macos-v1.3.2`、`v1.3.2` 或 `1.3.2`，推荐前者，以免触发仓库原有的 Android 标签构建任务。
- 只有同一正式版中同时存在对应架构的 ZIP 和 .sig 才会下载。推送代码、只推标签、只上传 APK 或 DMG、发布预览版，都不会触发 Mac 升级。为撤回已发布的错误版本，应另发一个更高的修复版本。
- 脚本为当前 Mac 架构出包。若要覆盖其他架构，需要在对应架构上构建并签名。上传后请勿重新压缩 ZIP，内容的任何变化都会使签名失效。

## 签名和安装

发布签名使用这台 Mac 登录钥匙串中的专用账户 `com.kopang0730.Animius.macOS`。应用只包含 `Resources/Info.plist` 中的公钥 `SUPublicEDKey`。不要将私钥放进仓库、安装包或 Release 附件。换电脑发版之前请妥善备份签名身份，参考 [Sparkle 签名工具文档](https://sparkle-project.org/documentation/)。当前客户端不支持在线更换信任的公钥，丢失原私钥后需手动安装信任新公钥的版本。

打包脚本使用固定版本和校验值的 Sparkle 2.11.2 命令行工具签署 ZIP，再通过 CryptoKit 独立验签。客户端使用自己的更新界面和安装逻辑，用户无需安装 Sparkle。客户端在收到安装确认后再次验证下载内容，核对应用标识、公钥、目标版本、系统要求和代码签名，在原目录交换新旧应用。若无法启动新版，尝试换回原应用。更新仅在可写、支持原子交换的目录内进行，无法写入时走手动安装。

发布签名与 Apple Developer ID 签名用途不同。目前构建脚本采用临时本地代码签名，尚未公证，其他 Mac 从网上下载后可能会受到系统安全策略限制。面向公众分发前应配置 Developer ID 签名和公证，在打包、签署更新 ZIP 前完成应用签名及公证处理。

## 不发布到 GitHub 的回归验证

在本机使用独立副本和内存中生成的一次性测试密钥，不读正式私钥。以下命令会创建一个新的测试目录，请传入尚不存在的路径。

```sh
Scripts/package.sh "$PWD/dist/update-check"
swift run AnimiusCheck --prepare-update-test "$PWD/dist/update-check/Animius.app" "$PWD/dist/update-fixture"
```

检查覆盖缓存复用、安装前不修改原应用、故意启动失败的回滚和确认后升级。网络检查和本地测试无法代替首次正式发布后从另一台 Mac 走完真实 GitHub 下载与系统授权流程。
