# Mac 与 Android 接着看

每个个人资料库使用一个随机配对码。无需注册账号，外出时 Mac 可以关机。第一次打开同步时，确认你是这个个人服务的使用者。此仓库的公开安装包不含服务账号、密钥或默认资料库。

## 首次配对

1. 打开已经配置个人服务的 Mac。点搜索框旁的云朵「跨端同步」，选择「启用本机同步」。如果系统要求访问钥匙串，请确认请求来自你安装的 Animius，项目名是「Animius 跨端同步配对码」。看到上次同步时间后，点「显示配对码」。
2. Android 安装同一 Release 中的 `Animius-版本号-android.apk`。点底部「时间表」，再点右上角的时钟图标打开「播放记录」。点云朵图标，再点「扫描 Mac 配对码」。扫描时才需要摄像头，也可以粘贴配对码。核对服务地址与 Mac 一致，再点「配对并合并」。
3. 在 Mac 暂停后，手机进入「播放记录」。最新看过的作品排在前面，显示集数和时间。点作品，再点「继续观看」。反过来，从手机切回 Mac 时，在「观看历史」点播放。
4. 如果刚切换设备，可以点「立即同步」。前台约每 30 秒拉取一次，修改收藏、暂停或播放中保存进度会触发同步。出门前若要立即关机，请先暂停，等 Mac 显示新的同步时间。断网期间保留本地记录，恢复网络后自动合并。

Android 同步版的包名为 `com.kopang0730.animius`，可与原版并存。系统会隔离两个应用的数据，原版已有的收藏不会自动导入。请保留原应用和原数据。

## 同步范围与隐私

- 仅同步两端共同支持的 Silisili、AGE 动漫。按片源、番剧路径、线路和分集路径精确匹配。网页改版、线路下架或两端可用线路不同可能影响续播。
- 收藏与观看进度分别合并。每集取时间较新的操作，手动倒退也生效。两台设备应开启系统自动校时。取消收藏和删除历史会同步，断网的旧记录不会直接恢复已删除内容。下载文件、临时播放链接、弹幕、主题和其他源留在本机。
- 设备使用 AES-GCM 加密番名、海报地址、观看时间、集数、位置及删除标记，服务端保存访问凭据的摘要、版本号和密文。HTTPS 服务可以看到连接信息及请求时间。单个加密资料库最多 1,500,000 字节。客户端使用版本号避免并发覆盖。
- 配对码能访问整个个人资料库，请勿转发、截图或上传。复制配对码可能把它留在系统剪贴板历史里，建议扫码。暂停或断开只影响当前设备，云端资料仍保留。如果遗失设备，应在服务端撤销该资料库并用保留有资料的设备重新配对。

## 搭建自己的服务

已经有配对码的用户无需执行本节。以下命令从仓库的 `sync/` 目录执行，需要 Mac、Swift、Node.js 24.11+、npm、jq 和已登录的 Cloudflare 账号。请使用独立的数据库和 Worker，确认同名资源没有被其他项目占用。部署前请查看自己的 [Workers](https://developers.cloudflare.com/workers/platform/pricing/) 和 [D1](https://developers.cloudflare.com/d1/platform/pricing/) 额度。

```sh
npm ci
npx cf auth login
export ANIMIUS_D1_ID="$(npx cf d1 create --name animius-sync | jq -er .uuid)"
npx cf d1 query "$ANIMIUS_D1_ID" --sql "$(cat schema.sql)"
npm test
npm run deploy -- --dry-run
npm run deploy
```

使用上一步输出的 workers.dev 主机名替换下面的示例。首次登记会将随机配对码写到本机登录钥匙串中，只向 D1 提交摘要。脚本遇到已有配对码会停止。请保留数据库 ID 和摘要，供以后部署与撤销使用，切勿把配对码写进配置或仓库。

```sh
export ACCOUNT_DIGEST="$(swift Provision.swift animius-sync.example.workers.dev)"
test "${#ACCOUNT_DIGEST}" = 64 && npx cf d1 query "$ANIMIUS_D1_ID" \
  --sql 'INSERT INTO libraries(account) VALUES(?)' --params "$ACCOUNT_DIGEST"
```

正常更新服务时，重新设定已有的 `ANIMIUS_D1_ID` 后运行 `npm run deploy`。客户端发版不会改动 Worker 或数据库。
