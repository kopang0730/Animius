pub mod catalog;
pub mod library;
pub mod media;
pub mod update;

use anyhow::{ensure, Context, Result};
use reqwest::{Client, Response};
use sha2::{Digest, Sha256};
use std::{io::Write, path::Path, time::Duration};

pub fn client() -> Result<Client> {
    Ok(Client::builder()
        .user_agent(concat!("Animius-Windows/", env!("CARGO_PKG_VERSION")))
        .https_only(true)
        .redirect(reqwest::redirect::Policy::none())
        .timeout(Duration::from_secs(30))
        .connect_timeout(Duration::from_secs(10))
        .build()?)
}
pub async fn bounded(mut response: Response, limit: usize) -> Result<Vec<u8>> {
    ensure!(
        response.status().is_success(),
        "服务器返回 HTTP {}",
        response.status().as_u16()
    );
    ensure!(
        response.content_length().unwrap_or(0) <= limit as u64,
        "文件超出大小限制"
    );
    let mut out = Vec::new();
    while let Some(chunk) = response.chunk().await? {
        ensure!(out.len() + chunk.len() <= limit, "文件超出大小限制");
        out.extend_from_slice(&chunk);
    }
    Ok(out)
}

pub fn atomic(path: &Path, data: &[u8]) -> Result<()> {
    let dir = path.parent().context("无效的保存目录")?;
    std::fs::create_dir_all(dir)?;
    let mut file = tempfile::NamedTempFile::new_in(dir)?;
    file.write_all(data)?;
    file.as_file().sync_all()?;
    file.persist(path)?;
    Ok(())
}
pub fn sha(bytes: &[u8]) -> String {
    format!("{:x}", Sha256::digest(bytes))
}
