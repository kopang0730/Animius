use crate::{
    atomic, bounded,
    catalog::{Episode, Show, Site},
    sha,
};
use aes_gcm::{
    aead::{Aead, AeadCore, OsRng},
    Aes256Gcm, KeyInit, Nonce,
};
use anyhow::{bail, ensure, Context, Result};
use base64::{engine::general_purpose::STANDARD, Engine};
use reqwest::{header::ETAG, Client};
use serde::{Deserialize, Serialize};
use std::{
    collections::BTreeMap,
    path::{Path, PathBuf},
    sync::Mutex,
    time::{SystemTime, UNIX_EPOCH},
};

const LIMIT: usize = 1_500_000;
pub fn now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis() as u64
}

#[derive(Clone, Serialize, Deserialize, PartialEq, Eq, Debug)]
pub struct Position {
    pub name: String,
    pub at: u64,
    pub position: u64,
    pub duration: u64,
}
#[derive(Default, Clone, Serialize, Deserialize, PartialEq, Eq, Debug)]
pub struct Entry {
    pub title: String,
    pub poster: String,
    pub star: u64,
    pub unstar: u64,
    pub cleared: u64,
    pub episodes: BTreeMap<String, Position>,
}
#[derive(Clone, Serialize, Deserialize, PartialEq, Eq, Debug)]
pub struct Library {
    pub version: u8,
    pub items: BTreeMap<String, Entry>,
}
impl Default for Library {
    fn default() -> Self {
        Self {
            version: 1,
            items: BTreeMap::new(),
        }
    }
}
impl Entry {
    fn changed(&self) -> u64 {
        self.star
            .max(self.episodes.values().map(|p| p.at).max().unwrap_or(0))
    }
    fn merge(&mut self, b: &Self) {
        if (b.changed(), &b.title, &b.poster) > (self.changed(), &self.title, &self.poster) {
            self.title = b.title.clone();
            self.poster = b.poster.clone();
        }
        self.unstar = self.unstar.max(b.unstar);
        self.cleared = self.cleared.max(b.cleared);
        self.star = self.star.max(b.star);
        if self.star <= self.unstar {
            self.star = 0;
        }
        for (id, new) in &b.episodes {
            let pos = self
                .episodes
                .entry(id.clone())
                .or_insert_with(|| new.clone());
            let duration = pos.duration.max(new.duration);
            if (new.at, new.position, new.duration, &new.name)
                > (pos.at, pos.position, pos.duration, &pos.name)
            {
                *pos = new.clone()
            }
            if pos.duration == 0 {
                pos.duration = duration;
            }
        }
        self.episodes.retain(|_, v| v.at > self.cleared);
        if self.star == 0 && self.episodes.is_empty() {
            self.title.clear();
            self.poster.clear();
        }
    }
}
impl Library {
    pub fn validate(&self) -> Result<()> {
        ensure!(self.version == 1, "无法读取此版本的资料库");
        for (path, item) in &self.items {
            let site = Site::identify(path)?;
            ensure!(
                item.title.encode_utf16().count() <= 1000
                    && item.poster.encode_utf16().count() <= 4096
                    && item.star.max(item.unstar).max(item.cleared) <= i64::MAX as u64,
                "无效的收藏记录"
            );
            for (key, p) in &item.episodes {
                ensure!(
                    site.belongs(path, key)
                        && p.at > 0
                        && p.at <= i64::MAX as u64
                        && p.name.encode_utf16().count() <= 512
                        && p.position.max(p.duration) <= 864_000_000,
                    "无效的观看记录"
                );
            }
        }
        Ok(())
    }
    pub fn partition(&self, extended: bool) -> Self {
        Self {
            version: 1,
            items: self
                .items
                .iter()
                .filter(|(k, _)| Site::identify(k).is_ok_and(|s| s.legacy() != extended))
                .map(|(k, v)| (k.clone(), v.clone()))
                .collect(),
        }
    }
    pub fn merge(&mut self, other: &Self) {
        for (k, v) in &other.items {
            self.items.entry(k.clone()).or_default().merge(v)
        }
    }
}

// Keep v1 JSON wire fields identical to Swift and Kotlin. A failed load never creates an empty replacement.
pub struct Store {
    path: PathBuf,
    library: Mutex<Library>,
}
impl Store {
    pub fn load(dir: &Path) -> Result<Self> {
        let path = dir.join("library-v1.json");
        let library: Library = match std::fs::read(&path) {
            Ok(b) => serde_json::from_slice(&b)?,
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Library::default(),
            Err(e) => return Err(e.into()),
        };
        library.validate()?;
        Ok(Self {
            path,
            library: Mutex::new(library),
        })
    }
    pub fn snapshot(&self) -> Library {
        self.library.lock().unwrap().clone()
    }
    fn change(&self, f: impl FnOnce(&mut Library)) -> Result<()> {
        let mut guard = self.library.lock().unwrap();
        let mut fresh = guard.clone();
        f(&mut fresh);
        fresh.validate()?;
        if fresh != *guard {
            atomic(&self.path, &serde_json::to_vec(&fresh)?)?;
            *guard = fresh;
        }
        Ok(())
    }
    pub fn apply(&self, remote: &Library) -> Result<()> {
        remote.validate()?;
        self.change(|db| db.merge(remote))
    }
    pub fn favorite(&self, show: Show, yes: bool) -> Result<()> {
        self.change(|db| {
            let entry = db.items.entry(show.id).or_default();
            if yes {
                entry.title = show.title;
                entry.poster = show.poster;
                entry.star = now().max(entry.unstar.saturating_add(1));
            } else {
                entry.unstar = now().max(entry.star).max(entry.unstar);
                entry.star = 0;
                if entry.episodes.is_empty() {
                    entry.title.clear();
                    entry.poster.clear();
                }
            }
        })
    }
    pub fn forget(&self, id: String) -> Result<()> {
        self.change(|db| {
            if let Some(item) = db.items.get_mut(&id) {
                item.cleared = item
                    .cleared
                    .max(now())
                    .max(item.episodes.values().map(|v| v.at).max().unwrap_or(0));
                item.episodes.clear();
                if item.star == 0 {
                    item.title.clear();
                    item.poster.clear();
                }
            }
        })
    }
    pub fn record(
        &self,
        show: &Show,
        episode: &Episode,
        position: u64,
        duration: u64,
    ) -> Result<()> {
        if position == 0 {
            return Ok(());
        }
        self.change(|db| {
            let item = db.items.entry(show.id.clone()).or_default();
            item.title = show.title.clone();
            item.poster = show.poster.clone();
            let old = item.episodes.get(&episode.id);
            let duration = if duration == 0 {
                old.map_or(0, |p| p.duration)
            } else {
                duration
            };
            item.episodes.insert(
                episode.id.clone(),
                Position {
                    name: episode.name.clone(),
                    at: now().max(item.cleared.saturating_add(1)),
                    position,
                    duration,
                },
            );
        })
    }
    pub fn resume(&self, s: &str, e: &str) -> u64 {
        let lock = self.library.lock().unwrap();
        let Some(p) = lock.items.get(s).and_then(|v| v.episodes.get(e)) else {
            return 0;
        };
        if p.position < 1000
            || (p.duration > 0 && p.position >= p.duration - (p.duration * 3 / 100).min(10000))
        {
            0
        } else {
            p.position
        }
    }
}

pub struct Account {
    pub host: String,
    secret: [u8; 32],
}
impl Account {
    pub fn parse(code: &str) -> Result<Self> {
        let invalid = "配对码无效，请从 Mac 重新复制";
        let parts: Vec<_> = code.trim().split(':').collect();
        ensure!(
            parts.len() == 3
                && parts[0] == "animius1"
                && parts[1].len() < 254
                && regex::Regex::new(r"^([a-z0-9-]+\.)+[a-z]+$")?.is_match(parts[1]),
            "{invalid}"
        );
        let secret = STANDARD
            .decode(parts[2])
            .ok()
            .and_then(|b| b.try_into().ok())
            .context(invalid)?;
        Ok(Self {
            host: parts[1].to_owned(),
            secret,
        })
    }
    pub fn token(&self) -> String {
        sha(&[b"animius-auth-v1".as_slice(), &self.secret].concat())
    }
    pub fn seal(&self, lib: &Library) -> Result<Vec<u8>> {
        lib.validate()?;
        let bytes = serde_json::to_vec(lib)?;
        ensure!(bytes.len() + 28 <= LIMIT, "资料库超过同步容量");
        let iv = Aes256Gcm::generate_nonce(&mut OsRng);
        let sealed = Aes256Gcm::new((&self.secret).into())
            .encrypt(&iv, bytes.as_ref())
            .ok()
            .context("加密失败")?;
        Ok([iv.as_slice(), &sealed].concat())
    }
    pub fn open(&self, data: &[u8]) -> Result<Library> {
        ensure!((28..=LIMIT).contains(&data.len()), "资料库大小无效");
        let bytes = Aes256Gcm::new((&self.secret).into())
            .decrypt(Nonce::from_slice(&data[..12]), &data[12..])
            .ok()
            .context("无法验证资料库，请确认配对码")?;
        let result: Library = serde_json::from_slice(&bytes).context("读取同步数据失败")?;
        result.validate()?;
        Ok(result)
    }
    fn endpoint(&self, extended: bool) -> String {
        format!(
            "https://{}/v1/{}",
            self.host,
            if extended { "extended" } else { "library" }
        )
    }
    pub async fn pull(&self, http: &Client) -> Result<(Library, String)> {
        self.pull_part(http, false).await
    }
    async fn pull_part(&self, http: &Client, extended: bool) -> Result<(Library, String)> {
        let response = http
            .get(self.endpoint(extended))
            .bearer_auth(self.token())
            .send()
            .await
            .context("无法连接同步服务")?;
        ensure!(
            response.status() == 200,
            "同步服务拒绝访问，请检查配对码或稍后重试"
        );
        let tag = response
            .headers()
            .get(ETAG)
            .context("缺少同步版本")?
            .to_str()?
            .to_string();
        ensure!(
            regex::Regex::new("^\"[0-9]{1,15}\"$")?.is_match(&tag),
            "同步版本无效"
        );
        let bytes = bounded(response, LIMIT).await?;
        let lib = if tag == "\"0\"" && bytes.is_empty() {
            Library::default()
        } else {
            self.open(&bytes)?
        };
        ensure!(lib == lib.partition(extended), "同步分区不匹配");
        Ok((lib, tag))
    }
    pub async fn exchange(&self, http: &Client, store: &Store) -> Result<()> {
        self.exchange_part(http, store, false).await?;
        self.exchange_part(http, store, true).await
    }
    async fn exchange_part(&self, http: &Client, store: &Store, extended: bool) -> Result<()> {
        for _ in 0..3 {
            let (remote, tag) = self.pull_part(http, extended).await?;
            let mut merged = store.snapshot().partition(extended);
            merged.merge(&remote);
            if merged != remote {
                let response = http
                    .put(self.endpoint(extended))
                    .bearer_auth(self.token())
                    .header("If-Match", tag)
                    .header("Content-Type", "application/octet-stream")
                    .body(self.seal(&merged)?)
                    .send()
                    .await
                    .context("同步暂时不可用")?;
                if response.status() == 412 {
                    continue;
                }
                ensure!(response.status() == 204, "同步提交失败，已保留本机记录");
            }
            return store.apply(&merged);
        }
        bail!("其他设备刚刚修改了记录，稍后自动重试")
    }
}
