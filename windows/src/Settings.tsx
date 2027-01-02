import { useState } from 'react'
import { ArrowDownToLine, CheckCircle2, Cloud, LockKeyhole, RefreshCw, ShieldCheck } from 'lucide-react'
import { syncHost, type Info } from './model'

export function SyncPanel({
  info,
  notice,
  busy,
  pair,
  sync,
  disconnect,
}: {
  info?: Info
  notice: string
  busy: boolean
  pair: (code: string) => void
  sync: () => void
  disconnect: () => void
}) {
  const [code, setCode] = useState('')
  const host = syncHost(code)
  return (
    <div className="panel">
      <Cloud size={32} />
      <h2>在 Mac、Android 和 Windows 上接着看</h2>
      <p>
        同步 Silisili 和 AGE
        动漫的收藏、线路、集数与播放位置。取消收藏和删除历史也会同步。其他片源的记录和下载文件留在本机。
      </p>
      {info?.credentialError ? (
        <p role="alert">无法读取配对信息，请检查 Windows 凭据管理器。</p>
      ) : info?.host ? (
        <div className="connection">
          <b>
            <CheckCircle2 size={17} />
            已连接 {info.host}
          </b>
          <p aria-live="polite">{notice}</p>
          <div className="row">
            <button className="primary" disabled={busy} onClick={sync}>
              <RefreshCw size={16} />
              立即同步
            </button>
            <button className="plain" disabled={busy} onClick={disconnect}>
              断开并移除配对码
            </button>
          </div>
        </div>
      ) : (
        <form
          autoComplete="off"
          onSubmit={(e) => {
            e.preventDefault()
            if (host) pair(code.trim())
          }}
        >
          <h3>导入配对码</h3>
          <p>
            在原 Mac
            的「跨端同步」中复制配对码，用密码管理器安全传递到这里。先核对服务地址，配对后会加密合并本机记录。
          </p>
          <input
            value={code}
            autoComplete="off"
            spellCheck={false}
            onChange={(e) => setCode(e.target.value)}
            placeholder="粘贴完整配对码"
            type="password"
            aria-label="配对码"
            maxLength={512}
          />
          <p>
            {code
              ? host
                ? '同步服务 · ' + host
                : '配对码格式不正确，请重新复制。'
              : '配对码仅保存在 Windows 凭据管理器。'}
          </p>
          <button className="primary" disabled={!info || !host || busy}>
            <LockKeyhole size={16} />
            {busy ? '验证中…' : '验证并合并'}
          </button>
        </form>
      )}
    </div>
  )
}
export function UpdatePanel({
  version,
  available,
  message,
  busy,
  check,
  install,
}: {
  version?: string
  available?: string
  message: string
  busy: boolean
  check: () => void
  install: () => void
}) {
  return (
    <div className="panel">
      <ShieldCheck size={32} />
      <h2>Animius for Windows</h2>
      <p>当前版本 {version || '…'} · x64</p>
      <p>启动时和运行期间每 6 小时检查一次 GitHub 新版本。新安装包在后台下载，通过签名校验后等你确认安装。</p>
      <div className="connection">
        <b aria-live="polite">
          {busy ? '正在检查并准备更新…' : available ? '新版本 ' + available + ' 已下载并验签' : message}
        </b>
        <div className="row">
          {available && (
            <button className="primary" disabled={busy} onClick={install}>
              <ArrowDownToLine size={16} />
              安装并重启
            </button>
          )}
          <button className="soft" disabled={busy} onClick={check}>
            <RefreshCw size={16} />
            检查更新
          </button>
        </div>
      </div>
    </div>
  )
}
