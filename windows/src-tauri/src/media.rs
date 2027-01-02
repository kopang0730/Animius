use crate::{
    atomic, bounded,
    catalog::{safe_url, Episode, Show, Site},
    library::Store,
    sha,
    update::github,
};
use anyhow::{bail, ensure, Context, Result};
use reqwest::{Client, Url};
use serde::{Deserialize, Serialize};
use std::{
    fs,
    io::{BufRead, BufReader},
    path::{Path, PathBuf},
    process::Command,
    sync::atomic::{AtomicU64, Ordering},
    time::Duration,
};

const PLAYER:&str="https://github.com/shinchiro/mpv-winbuild-cmake/releases/download/20261210/mpv-x86_64-20261210-git-afd386480c.7z";
const ARCHIVE: &str = "f91b579ecbbf620c7dcd4de100e5a79589fb5ea224e9d2e95c78c792d5eea63a";
const FILES: [(&str, &str); 2] = [
    (
        "mpv.exe",
        "96339a3869bdbaeb4dde87bd38bada73dfdd7ac36a9b8b3139a27d947e5dc1f0",
    ),
    (
        "d3dcompiler_43.dll",
        "4b074a3976399dc735484f5d43d04b519b7bdee8ac719d9ab8ed6bd4e6be0345",
    ),
];
fn installed(dir: &Path) -> bool {
    FILES
        .iter()
        .all(|(n, h)| fs::read(dir.join(n)).is_ok_and(|b| sha(&b) == *h))
}
fn extract(dir: &Path, bytes: &[u8]) -> Result<()> {
    ensure!(sha(bytes) == ARCHIVE, "播放器下载校验失败");
    fs::create_dir_all(dir)?;
    let temp = tempfile::tempdir_in(dir)?;
    let zip = temp.path().join("mpv.7z");
    fs::write(&zip, bytes)?;
    sevenz_rust2::decompress_file(zip, temp.path())?;
    ensure!(installed(temp.path()), "播放器文件不完整");
    for (name, _) in FILES {
        atomic(&dir.join(name), &fs::read(temp.path().join(name))?)?;
    }
    Ok(())
}
pub async fn player(http: &Client, dir: PathBuf) -> Result<PathBuf> {
    let path = dir.join("mpv.exe");
    if !installed(&dir) {
        let data = github(http, PLAYER, 40_000_000).await?;
        tokio::task::spawn_blocking(move || extract(&dir, &data)).await??;
    }
    Ok(path)
}

fn danmaku(xml: &str) -> Result<String> {
    ensure!(xml.len() <= 6_000_000, "弹幕文件过大");
    let doc = roxmltree::Document::parse(xml).context("请使用 B 站 XML 弹幕文件")?;
    let mut events = Vec::new();
    for d in doc
        .descendants()
        .filter(|n| n.has_tag_name("d"))
        .take(50_000)
    {
        let mut parts = d.attribute("p").unwrap_or_default().split(',');
        let Some(t) = parts
            .next()
            .and_then(|v| v.parse::<f64>().ok())
            .filter(|t| (0.0..86400.).contains(t))
        else {
            continue;
        };
        let text = d
            .text()
            .unwrap_or("")
            .replace(['\\', '{', '}', '\n', '\r'], " ")
            .chars()
            .take(80)
            .collect::<String>();
        if !text.trim().is_empty() {
            events.push(((t * 100.) as u32, text))
        }
    }
    ensure!(!events.is_empty(), "未找到有效弹幕");
    events.sort_by_key(|e| e.0);
    let stamp = |t: u32| {
        format!(
            "{}:{:02}:{:02}.{:02}",
            t / 360000,
            t / 6000 % 60,
            t / 100 % 60,
            t % 100
        )
    };
    let mut ass=String::from("[Script Info]\nScriptType: v4.00+\nPlayResX: 1280\nPlayResY: 720\n[V4+ Styles]\nFormat: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding\nStyle: Default,Microsoft YaHei,30,&H00FFFFFF,&H00FFFFFF,&H50000000,&H00000000,0,0,0,0,100,100,0,0,1,1.4,0,7,0,0,0,1\n[Events]\nFormat: Layer,Start,End,Style,Name,MarginL,MarginR,MarginV,Effect,Text\n");
    let mut rows = [0; 10];
    for (t, text) in events {
        let Some(i) = rows.iter().position(|v| *v <= t) else {
            continue;
        };
        rows[i] = t + 260;
        let y = 12 + i * 39;
        let width = text.chars().count() * 32;
        ass += &format!(
            "Dialogue: 0,{},{},Default,,0,0,0,,{{\\move(1280,{y},-{width},{y})}}{text}\n",
            stamp(t),
            stamp(t + 750)
        );
    }
    Ok(ass)
}
#[derive(Serialize, Deserialize, Clone)]
pub struct Video {
    pub show: Show,
    pub episode: Episode,
}
impl Video {
    pub fn site(&self) -> Result<Site> {
        let s = Site::identify(&self.show.id)?;
        ensure!(
            s.belongs(&self.show.id, &self.episode.id),
            "剧集与番剧不匹配"
        );
        Ok(s)
    }
    fn key(&self) -> String {
        sha(self.episode.id.as_bytes())
    }
    pub fn local(&self, dir: &Path) -> Option<PathBuf> {
        ["mp4", "ts"]
            .iter()
            .map(|ext| dir.join(format!("{}.{ext}", self.key())))
            .find(|p| p.is_file())
    }
    pub fn remove(&self, dir: &Path) -> Result<()> {
        self.site()?;
        if let Some(file) = self.local(dir) {
            fs::remove_file(file)?;
        }
        fs::remove_file(dir.join(format!("{}.json", self.key())))?;
        Ok(())
    }
}
pub fn downloads(dir: &Path) -> Result<Vec<Video>> {
    if !dir.exists() {
        return Ok(vec![]);
    }
    let mut items = Vec::new();
    for file in fs::read_dir(dir)? {
        let file = file?.path();
        if file.extension().and_then(|v| v.to_str()) != Some("json") {
            continue;
        }
        if let Ok(v) = serde_json::from_slice::<Video>(&fs::read(&file)?) {
            if v.site().is_ok() && v.local(dir).is_some() {
                items.push(v)
            }
        }
    }
    items.sort_by(|a, b| (&a.show.title, &a.episode.name).cmp(&(&b.show.title, &b.episode.name)));
    Ok(items)
}

fn playlist(url: &Url, data: &str) -> Result<(bool, Vec<Url>)> {
    ensure!(
        data.trim_start().starts_with("#EXTM3U")
            && !data.contains("#EXT-X-KEY")
            && !data.contains("#EXT-X-MAP")
            && !data.contains("#EXT-X-BYTERANGE")
            && !data.contains("#EXT-X-SESSION-KEY"),
        "仅支持下载普通 MP4 或未加密的 TS 点播流"
    );
    let master = data.contains("#EXT-X-STREAM-INF");
    ensure!(master || data.contains("#EXT-X-ENDLIST"), "仅支持点播下载");
    let parts: Vec<Url> = data
        .lines()
        .map(str::trim)
        .filter(|l| !l.starts_with('#') && !l.is_empty())
        .map(|v| url.join(v))
        .collect::<Result<_, _>>()?;
    ensure!(
        (1..=5000).contains(&parts.len()) && parts.iter().all(safe_url),
        "分片地址无效"
    );
    Ok((master, parts))
}
async fn get(http: &Client, mut url: Url) -> Result<reqwest::Response> {
    for _ in 0..5 {
        ensure!(safe_url(&url), "链接无效");
        let res = http
            .get(url.clone())
            .timeout(Duration::from_secs(1800))
            .send()
            .await?;
        if !res.status().is_redirection() {
            ensure!(
                res.status() == 200,
                "下载失败，HTTP {}",
                res.status().as_u16()
            );
            return Ok(res);
        }
        url = url.join(
            res.headers()
                .get("location")
                .context("重定向无效")?
                .to_str()?,
        )?;
    }
    bail!("重定向过多")
}
pub async fn download(
    http: &Client,
    video: &Video,
    dir: &Path,
    progress: &AtomicU64,
) -> Result<()> {
    let s = video.site()?;
    ensure!(video.local(dir).is_none(), "该集已下载");
    let url = s.stream(http, &video.show.id, &video.episode.id).await?;
    save_video(http, url, video, dir, progress).await
}

async fn save_video(
    http: &Client,
    mut url: Url,
    video: &Video,
    dir: &Path,
    progress: &AtomicU64,
) -> Result<()> {
    let ts = url.path().to_lowercase().ends_with(".m3u8");
    let mut parts = vec![];
    if ts {
        for _ in 0..3 {
            let res = get(http, url).await?;
            let base = res.url().clone();
            let bytes = bounded(res, 2_000_000).await?;
            let (master, entries) = playlist(&base, std::str::from_utf8(&bytes)?)?;
            if !master {
                parts = entries;
                break;
            }
            url = entries[0].clone();
        }
        ensure!(!parts.is_empty(), "无法找到下载线路");
    } else {
        parts.push(url);
    }
    fs::create_dir_all(dir)?;
    let file = tempfile::NamedTempFile::new_in(dir)?;
    let mut writer = tokio::fs::File::from_std(file.reopen()?);
    let mut total = 0u64;
    let mut head = Vec::new();
    for (i, segment) in parts.iter().enumerate() {
        let mut response = get(http, segment.clone()).await?;
        let size = response.content_length().unwrap_or(0);
        let mut downloaded = 0;
        while let Some(chunk) = response.chunk().await? {
            if head.len() < 12 {
                head.extend(chunk.iter().take(12 - head.len()));
            }
            total += chunk.len() as u64;
            downloaded += chunk.len() as u64;
            ensure!(total < 8_000_000_000, "单集下载已超过 8 GB");
            tokio::io::AsyncWriteExt::write_all(&mut writer, &chunk).await?;
            let percent = (100 * downloaded).checked_div(size).unwrap_or(0);
            progress.store(
                (100 * i as u64 + percent) / parts.len() as u64,
                Ordering::Relaxed,
            );
        }
        ensure!(
            downloaded > 0 && (size == 0 || size == downloaded),
            "文件不完整"
        );
    }
    ensure!(
        if ts {
            head.first() == Some(&0x47)
        } else {
            head.get(4..8) == Some(b"ftyp")
        },
        "当前线路不支持离线下载"
    );
    writer.sync_all().await?;
    drop(writer);
    let id = video.key();
    atomic(&dir.join(format!("{id}.json")), &serde_json::to_vec(video)?)?;
    file.persist(dir.join(format!("{id}.{}", if ts { "ts" } else { "mp4" })))?;
    Ok(())
}

pub struct Playback {
    pub player: PathBuf,
    pub input: String,
    pub video: Video,
    pub speed: f64,
    pub xml: String,
    pub restart: bool,
}
impl Playback {
    pub fn run(self, store: &Store) -> Result<()> {
        ensure!(
            self.video.site()?.native() && (0.5..=3.0).contains(&self.speed),
            "播放参数无效"
        );
        let temp = tempfile::tempdir()?;
        fs::write(
            temp.path().join("progress.lua"),
            include_bytes!("progress.lua"),
        )?;
        let log = temp.path().join("position.tsv");
        fs::File::create(&log)?;
        let mut lines = BufReader::new(fs::File::open(log)?);
        let Video { show, episode } = self.video;
        let start = if self.restart {
            0
        } else {
            store.resume(&show.id, &episode.id)
        };
        // HLS demuxing needs access to the playlist's referenced segments.
        // Keep it disabled for single-file and offline playback.
        let hls = self
            .input
            .split(['?', '#'])
            .next()
            .is_some_and(|p| p.to_ascii_lowercase().ends_with(".m3u8"));
        let mut cmd = Command::new(self.player);
        cmd.current_dir(temp.path())
            .args([
                "--no-config",
                "--load-scripts=no",
                "--ytdl=no",
                if hls {
                    "--access-references=yes"
                } else {
                    "--access-references=no"
                },
                "--load-unsafe-playlists=no",
                "--autoload-files=no",
                "--osc=yes",
                "--script-opts=osc-hidetimeout=1800,osc-visibility=auto",
                "--cursor-autohide=1800",
                "--auto-window-resize=no",
                "--force-window=immediate",
                "--script=progress.lua",
                "--no-terminal",
            ])
            .arg(format!(
                "--title=Animius · {} · {}",
                show.title.replace('$', ""),
                episode.name.replace('$', "")
            ))
            .arg(format!("--speed={}", self.speed))
            .arg(format!("--start={}", start as f64 / 1000.));
        if !self.xml.is_empty() {
            fs::write(temp.path().join("comments.ass"), danmaku(&self.xml)?)?;
            cmd.arg("--sub-file=comments.ass");
        }
        #[cfg(test)]
        cmd.args(["--vo=null", "--ao=null", "--force-window=no"]);
        #[cfg(windows)]
        {
            use std::os::windows::process::CommandExt;
            cmd.creation_flags(0x08000000);
        }
        let mut child = cmd
            .arg("--")
            .arg(self.input)
            .spawn()
            .context("无法启动 mpv")?;
        let mut last = (0, 0);
        let mut save_failed = false;
        loop {
            let status = child.try_wait()?;
            let mut sample = String::new();
            let mut latest = None;
            while lines.read_line(&mut sample)? > 0 {
                if let Some((pos, duration)) = sample.trim().split_once('\t') {
                    if let (Ok(p), Ok(d)) = (pos.parse::<u64>(), duration.parse::<u64>()) {
                        latest = Some((p, d))
                    }
                }
                sample.clear();
            }
            let (mut p, d) = latest.unwrap_or(last);
            if status.is_some() && temp.path().join("finished").exists() && d > 0 {
                p = d
            }
            if p != 0 && (p, d) != last {
                save_failed = store.record(&show, &episode, p, d).is_err();
                last = (p, d);
            }
            if let Some(code) = status {
                ensure!(!save_failed, "无法保存播放进度，请检查本机存储");
                ensure!(code.success(), "播放器未能打开视频，请切换线路或在原站观看");
                break;
            }
            std::thread::sleep(Duration::from_millis(400));
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn safe_playlists_and_comments() {
        let url = Url::parse("https://example.org/a/m.m3u8").unwrap();
        let good = "#EXTM3U\n#EXTINF:10,\nclip.ts\n#EXT-X-ENDLIST\n";
        assert_eq!(
            playlist(&url, good).unwrap().1[0].as_str(),
            "https://example.org/a/clip.ts"
        );
        for bad in [
            "file:///etc/passwd",
            "http://localhost/video",
            "https://127.0.0.1/a",
        ] {
            assert!(playlist(&url, &good.replace("clip.ts", bad)).is_err());
        }
        assert!(playlist(&url, &format!("{good}#EXT-X-KEY:METHOD=AES-128")).is_err());
        let ass = danmaku(r#"<i><d p="1.25,1">{\an8}测试</d></i>"#).unwrap();
        assert!(ass.contains("0:00:01.25") && ass.contains("测试") && !ass.contains("\\an8"));
    }
    #[test]
    #[ignore = "uses a local pinned player archive"]
    fn unpack() {
        let tmp = tempfile::tempdir().unwrap();
        let bytes = fs::read(std::env::var_os("PLAYER_ARCHIVE").unwrap()).unwrap();
        extract(tmp.path(), &bytes).unwrap();
        assert!(installed(tmp.path()));
    }
    #[tokio::test]
    #[ignore = "launched by node tests/worker.mjs"]
    async fn local_worker_download() -> Result<()> {
        let dir = tempfile::tempdir()?;
        let cert = reqwest::Certificate::from_pem(&std::fs::read(std::env::var("MOCK_CERT")?)?)?;
        let addr = format!("127.0.0.1:{}", std::env::var("MOCK_PORT")?.parse::<u16>()?).parse()?;
        let http = reqwest::Client::builder()
            .no_proxy()
            .https_only(true)
            .resolve("media.example", addr)
            .add_root_certificate(cert)
            .redirect(reqwest::redirect::Policy::none())
            .build()?;
        let video = Video {
            show: Show {
                id: "/detail/100".into(),
                title: "下载".into(),
                ..Default::default()
            },
            episode: Episode {
                id: "/play/100/1/1".into(),
                name: "第1集".into(),
            },
        };
        let progress = AtomicU64::new(0);
        let url = Url::parse("https://media.example/bars.mp4")?;
        save_video(&http, url.clone(), &video, dir.path(), &progress).await?;
        assert_eq!(downloads(dir.path())?.len(), 1);
        assert_eq!(
            fs::read(video.local(dir.path()).unwrap())?,
            include_bytes!("../../tests/bars.mp4")
        );
        video.remove(dir.path())?;
        assert!(save_video(
            &http,
            url.join("/invalid.mp4")?,
            &video,
            dir.path(),
            &progress
        )
        .await
        .is_err());
        assert!(video.local(dir.path()).is_none());
        assert!(downloads(dir.path())?.is_empty());
        Ok(())
    }
    #[cfg(windows)]
    #[tokio::test]
    #[ignore = "downloads the pinned Windows player"]
    async fn silent_playback() {
        let tmp = tempfile::tempdir().unwrap();
        let player = player(&crate::client().unwrap(), tmp.path().join("mpv"))
            .await
            .unwrap();
        let store = Store::load(tmp.path()).unwrap();
        let show = Show {
            id: "/detail/123".into(),
            title: "播放测试".into(),
            ..Default::default()
        };
        let episode = Episode {
            id: "/play/123/2/4".into(),
            name: "第4集".into(),
        };
        for fixture in ["../tests/bars.mp4", "../tests/silent/index.m3u8"] {
            store.record(&show, &episode, 2500, 8000).unwrap();
            let input = fs::canonicalize(fixture)
                .unwrap()
                .to_string_lossy()
                .trim_start_matches(r"\\?\")
                .to_owned();
            let playback = Playback {
                player: player.clone(),
                input,
                video: Video {
                    show: show.clone(),
                    episode: episode.clone(),
                },
                speed: 1.5,
                xml: r#"<i><d p="3.25,1">弹幕测试</d></i>"#.into(),
                restart: false,
            };
            playback.run(&store).unwrap();
            let state = store.snapshot();
            let record = &state.items[&show.id].episodes[&episode.id];
            println!(
                "mpv {fixture} position={} duration={}",
                record.position, record.duration
            );
            assert!(record.position > 6000 && record.duration >= 7900);
            assert_eq!(store.resume(&show.id, &episode.id), 0);
        }
    }
}
