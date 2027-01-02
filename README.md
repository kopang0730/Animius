# Animius

一个简洁的播放动漫的App，支持下载，弹幕，多数据源等功能，使用[Jetpack Compose](https://developer.android.com/jetpack?hl=zh-cn)
进行开发

## Windows、Mac 和 Android

[Windows x64 版本](https://github.com/kopang0730/Animius/releases?q=windows-v) · [Windows 使用与发版](windows/README.md) · [Mac 和 Android 最新版](https://github.com/kopang0730/Animius/releases/latest) · [跨端同步指南](sync/README.md)

Windows 10 / 11 请下载文件名以 `windows-x64-setup.exe` 结尾的安装程序。支持浅色界面、搜索和分类、时间表、选集、mpv 播放、倍速、XML 弹幕、离线下载、收藏、历史和应用内更新。首次播放会下载并校验 mpv。导入同一个配对码后，Windows、Mac 和 Android 同步版从 1.5.0 起共享 Silisili、AGE、GiriGiri、AnimeX 和青空次元的收藏、集数与播放位置。

## Mac 和 Android 同步版

[下载两个客户端](https://github.com/kopang0730/Animius/releases/latest) · [跨端同步指南](sync/README.md) · [标签发版](macos/RELEASE.md)

Mac 下载 DMG，Android 下载 APK。已配对的设备升级后沿用原配对码。配对码来自个人服务，公开安装包不带共享账号。Android 同步版使用独立包名，可与下方原版并存。

## macOS 客户端

[下载 Mac 版](https://github.com/kopang0730/Animius/releases) · [使用与构建说明](macos/README.md) · [维护者发版指南](macos/RELEASE.md)

Mac 版适用于 Apple 芯片和 macOS 14 及以上系统。下载文件名以 `arm64.dmg` 结尾的安装镜像，将 Animius 拖入「应用程序」。当前为本地签名构建，未经 Apple 公证。支持分类搜索、每周排期、离线下载、弹幕和应用内更新。Silisili、AGE 动漫和 GiriGiri 可在应用内播放，AnimeX 和青空次元可在内置网页中播放。原站播放器允许读取时间时会自动记录和续播。在外部浏览器观看或读不到时间时，可用「记进度」填写分钟和秒。

## Android 原版如何下载安装

点击此链接[下载地址](https://github.com/Lanlinju/Anime/releases/latest)
前往下载页面，然后选择下载以`.apk`结尾的文件。Android
TV或者系统版本低于安卓8.0的，请点击查看[这里](https://github.com/lanlinju/Anime/releases/tag/v1.2.1)

## 应用截图

<table>
  <tr>
    <td><img src="./image/week.jpg" alt="week"/></td>
    <td><img src="./image/home.jpg" alt="home"/></td>
    <td><img src="./image/favourite.jpg" alt="favourite"/></td>
  <tr>
  <tr>
    <td><img src="./image/detail.jpg" alt="detail"/></td>
    <td><img src="./image/history.jpg" alt="history"/></td>
    <td><img src="./image/download_episode.jpg" alt="download episode"/></td>
  </tr>
  <tr>
    <td colspan="3"><img src="./image/player.jpg" alt="player"/></td>
  </tr>
</table>

## 相关功能


- [x] 首页推荐
- [x] 番剧搜索
- [x] 番剧时间表
- [x] 多数据源支持
- [x] 历史记录
- [x] 番剧下载
- [x] 番剧收藏
- [x] 动态主题颜色
- [x] 视频播放器
- [x] 倍速播放
- [x] 外部播放器播放
- [ ] 选择下载目录
- [x] 弹幕功能
- [ ] BT资源下载
- [ ] 多平台 (Compose Multiplatform)

## Architecture

使用的是[Google应用架构指南](https://developer.android.com/topic/architecture), MVVM 和 Clean
Architecture

## 参考来源

视频弹幕源来自于[弹弹play](https://www.dandanplay.com)开放API

- [SakuraAnime](https://github.com/670848654/SakuraAnime)：樱花动漫网站数据解析参考实现来源
- [Animite](https://github.com/imashnake0/Animite)：应用UI设计参考实现来源
- [compose-video-player](https://github.com/imherrera/compose-video-player)：Exoplayer视频播放器封装参考实现来源
- [FreeToPlay](https://github.com/qababadr/FreeToPlay)：应用MVVM架构参考实现来源
- [DownloadX](https://github.com/ssseasonnn/DownloadX)：视频文件下载功能参考实现来源
- [Animeko](https://github.com/open-ani/animeko)：视频弹幕功能参考实现来源
