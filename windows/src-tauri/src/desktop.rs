use crate::credentials;
use animius::{
    catalog::{Filter, Show, Site},
    client,
    library::{Account, Store},
    media::{self, Playback, Video},
    update,
};
use anyhow::{ensure, Context, Result};
use reqwest::Client;
use serde::Deserialize;
use serde_json::{json, Value};
use std::{
    path::PathBuf,
    process::Command,
    sync::{
        atomic::{AtomicBool, AtomicU64, Ordering},
        Arc,
    },
};
use tauri::{AppHandle, Manager, State, WindowEvent};
use tokio::sync::Mutex;

struct Desktop {
    dir: PathBuf,
    store: Arc<Store>,
    http: Client,
    sync: Mutex<()>,
    updates: Mutex<()>,
    playing: Mutex<()>,
    watching: Arc<AtomicBool>,
    download: Mutex<()>,
    progress: AtomicU64,
}

#[derive(Deserialize)]
#[serde(tag = "op", rename_all = "camelCase")]
enum Request {
    Info,
    Library,
    Downloads,
    Progress,
    Browse {
        site: Site,
        filter: Filter,
    },
    Schedule {
        site: Site,
    },
    Details {
        show: Show,
    },
    Link {
        url: String,
    },
    Favorite {
        show: Show,
        yes: bool,
    },
    Forget {
        id: String,
    },
    Pair {
        code: String,
    },
    Sync,
    Disconnect,
    Play {
        video: Video,
        speed: f64,
        xml: String,
        restart: bool,
    },
    Checkpoint {
        video: Video,
        position: u64,
    },
    Browser {
        video: Video,
    },
    Download {
        video: Video,
    },
    Remove {
        video: Video,
    },
    Folder,
    CheckUpdate,
    Install {
        version: String,
    },
}

impl Desktop {
    async fn play_site(
        &self,
        app: &AppHandle,
        video: &Video,
        site: Site,
        restart: bool,
    ) -> Result<()> {
        use tauri::{webview::NewWindowResponse, WebviewUrl, WebviewWindowBuilder};
        let url = format!("{}{}", site.origin(), video.episode.id);
        let resume = if restart {
            0
        } else {
            self.store.resume(&video.show.id, &video.episode.id)
        };
        let code = format!(
            "{}({}, {})",
            include_str!("../../../app/src/main/assets/animius-progress.js"),
            serde_json::to_string(&url)?,
            resume
        );
        // Remote content gets no command privileges. Only accept a bounded numeric pair.
        let window =
            WebviewWindowBuilder::new(app, "site-player", WebviewUrl::External(url.parse()?))
                .title(format!("{} · {}", video.show.title, video.episode.name))
                .inner_size(1080., 720.)
                .on_navigation(move |to| to.origin().ascii_serialization() == site.origin())
                .on_new_window(|_, _| NewWindowResponse::Deny)
                .disable_drag_drop_handler()
                .build()?;
        let (tx, mut rx) = tokio::sync::mpsc::channel::<[u64; 2]>(1);
        let mut last = resume;
        let mut tick = tokio::time::interval(std::time::Duration::from_secs(2));
        loop {
            tokio::select! {
                _ = tick.tick() => {
                    if app.get_webview_window("site-player").is_none() { break; }
                    let tx = tx.clone();
                    if window.eval_with_callback(&code, move |raw| {
                        if raw.len() > 64 { return; }
                        if let Ok(pair) = serde_json::from_str::<[u64; 2]>(&raw) {
                            let _ = tx.try_send(pair);
                        }
                    }).is_err() { break; }
                }
                Some([position, duration]) = rx.recv() => {
                    if position != last && (1000..=duration).contains(&position) && duration <= 864000000 {
                        self.store.record(&video.show, &video.episode, position, duration)?;
                        last = position;
                    }
                }
            }
        }
        Ok(())
    }

    async fn handle(&self, app: AppHandle, input: Request) -> Result<Value> {
        let downloads = self.dir.join("downloads");
        let updates = self.dir.join("updates");
        let version = &app.package_info().version;
        let result = match input {
            Request::Info => {
                if let Some(window) = app.get_webview_window("main") {
                    let _ = window.set_title(&format!("Animius {version}"));
                }
                let host = credentials::read()
                    .and_then(|v| v.map(|c| Account::parse(&c).map(|a| a.host)).transpose());
                json!({"version":version.to_string(),"host":host.as_ref().ok().and_then(|v|v.as_ref()),
                    "credentialError":host.is_err(),"player":self.dir.join("mpv/mpv.exe").exists()})
            }
            Request::Browse { site, filter } => json!(site.browse(&self.http, filter).await?),
            Request::Schedule { site } => json!(site.schedule(&self.http).await?),
            Request::Details { show } => {
                json!(Site::identify(&show.id)?.details(&self.http, show).await?)
            }
            Request::Link { url } => json!(Site::from_link(&url)?),
            Request::Favorite { show, yes } => {
                self.store.favorite(show, yes)?;
                json!(self.store.snapshot())
            }
            Request::Forget { id } => {
                self.store.forget(id)?;
                json!(self.store.snapshot())
            }
            Request::Library => json!(self.store.snapshot()),
            Request::Pair { code } => {
                let _lock = self.sync.lock().await;
                let account = Account::parse(&code)?;
                ensure!(credentials::read()?.is_none(), "已有配对，请先断开当前同步");
                account.pull(&self.http).await?;
                credentials::save(code.trim())?;
                json!(account.host)
            }
            Request::Sync => {
                let _lock = self.sync.lock().await;
                let account = Account::parse(&credentials::read()?.context("尚未配对")?)?;
                account.exchange(&self.http, &self.store).await?;
                json!(self.store.snapshot())
            }
            Request::Disconnect => {
                let _lock = self.sync.lock().await;
                credentials::clear()?;
                Value::Null
            }
            Request::Checkpoint { video, position } => {
                ensure!(
                    !video.site()?.native() && (1000..=864000000).contains(&position),
                    "时间无效"
                );
                self.store
                    .record(&video.show, &video.episode, position, 0)?;
                json!(self.store.snapshot())
            }
            Request::Browser { video } => {
                let site = video.site()?;
                open::that(format!("{}{}", site.origin(), video.episode.id))?;
                Value::Null
            }
            Request::Folder => {
                std::fs::create_dir_all(&downloads)?;
                open::that(downloads)?;
                Value::Null
            }
            Request::Play {
                video,
                speed,
                xml,
                restart,
            } => {
                let _play = self.playing.try_lock().context("请先关闭正在播放的窗口")?;
                let site = video.site()?;
                if !site.native() {
                    self.play_site(&app, &video, site, restart).await?;
                    return Ok(Value::Null);
                }
                let player = media::player(&self.http, self.dir.join("mpv")).await?;
                let input = if let Some(file) = video.local(&downloads) {
                    file.to_string_lossy().into_owned()
                } else {
                    site.stream(&self.http, &video.show.id, &video.episode.id)
                        .await?
                        .to_string()
                };
                let play = Playback {
                    player,
                    input,
                    video,
                    speed,
                    xml,
                    restart,
                };
                let store = self.store.clone();
                let active = self.watching.clone();
                tokio::task::spawn_blocking(move || {
                    active.store(true, Ordering::Release);
                    let result = play.run(&store);
                    active.store(false, Ordering::Release);
                    result
                })
                .await??;
                Value::Null
            }
            Request::Download { video } => {
                let _download = self.download.try_lock().context("请等当前下载结束")?;
                self.progress.store(0, Ordering::Relaxed);
                media::download(&self.http, &video, &downloads, &self.progress).await?;
                json!(media::downloads(&downloads)?)
            }
            Request::Progress => json!(self.progress.load(Ordering::Relaxed)),
            Request::Downloads => json!(media::downloads(&downloads)?),
            Request::Remove { video } => {
                let _guard = self.download.try_lock().context("请等当前下载结束")?;
                let _play = self.playing.try_lock().context("请先关闭播放器")?;
                video.remove(&downloads)?;
                json!(media::downloads(&downloads)?)
            }
            Request::CheckUpdate => {
                let _lock = self.updates.lock().await;
                json!(update::check(&self.http, &updates, version).await?)
            }
            Request::Install { version: target } => {
                let _lock = self.updates.lock().await;
                let _play = self.playing.try_lock().context("请先关闭播放器")?;
                let _downloading = self.download.try_lock().context("请等当前下载结束")?;
                let _sync = self.sync.lock().await;
                let installer = update::verified_path(&updates, &target.parse()?, version)?;
                Command::new(installer)
                    .args(["/S", "/UPDATE", "/R"])
                    .spawn()
                    .context("安装程序启动失败")?;
                app.exit(0);
                Value::Null
            }
        };
        Ok(result)
    }
}

#[tauri::command]
async fn request(
    window: tauri::WebviewWindow,
    app: AppHandle,
    state: State<'_, Desktop>,
    input: Request,
) -> Result<Value, String> {
    if window.label() != "main" {
        return Err("此窗口没有操作权限".to_string());
    }
    state.handle(app, input).await.map_err(|e| {
        // Never return signed media URLs or HTTP headers to the WebView.
        if e.is::<reqwest::Error>() {
            "网络连接失败，请稍后重试或切换线路".to_string()
        } else {
            e.to_string()
        }
    })
}

pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _, _| {
            if let Some(window) = app.get_webview_window("main") {
                let _ = window.unminimize();
                let _ = window.set_focus();
            }
        }))
        .setup(|app| {
            let dir = app.path().app_local_data_dir()?;
            let store = Arc::new(Store::load(&dir)?);
            app.manage(Desktop {
                store,
                dir,
                http: client()?,
                sync: Mutex::new(()),
                updates: Mutex::new(()),
                playing: Mutex::new(()),
                watching: Arc::new(AtomicBool::new(false)),
                download: Mutex::new(()),
                progress: AtomicU64::new(0),
            });
            Ok(())
        })
        .on_window_event(|window, event| {
            if let WindowEvent::CloseRequested { api, .. } = event {
                if window.label() == "main"
                    && window.state::<Desktop>().watching.load(Ordering::Acquire)
                {
                    api.prevent_close();
                    let _ = window.minimize();
                }
            }
        })
        .invoke_handler(tauri::generate_handler![request])
        .run(tauri::generate_context!())
        .expect("Animius 无法启动");
}
