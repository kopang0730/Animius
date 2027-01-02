use crate::{atomic, bounded, catalog::safe_url, sha};
use anyhow::{bail, ensure, Context, Result};
use base64::{engine::general_purpose::STANDARD, Engine};
use ed25519_dalek::{Signature, VerifyingKey};
use reqwest::{Client, Url};
use semver::Version;
use serde::Deserialize;
use std::{
    path::{Path, PathBuf},
    time::Duration,
};

const REPO: &str = "kopang0730/Animius";
const KEY: &str = include_str!("../update.pub");
const MAX: usize = 150 * 1024 * 1024;
#[derive(Deserialize)]
struct Release {
    tag_name: String,
    draft: bool,
    prerelease: bool,
    assets: Vec<Asset>,
}
#[derive(Deserialize)]
struct Asset {
    name: String,
}

fn installer(version: &Version) -> String {
    format!("Animius-{version}-windows-x64-setup.exe")
}
fn newest(entries: Vec<Release>, current: &Version) -> Option<Version> {
    entries
        .into_iter()
        .filter(|r| !r.draft && !r.prerelease)
        .filter_map(|r| {
            let v = Version::parse(r.tag_name.strip_prefix("windows-v")?).ok()?;
            if !v.pre.is_empty() || !v.build.is_empty() || v <= *current {
                return None;
            }
            let file = installer(&v);
            [file.clone(), format!("{file}.sig")]
                .iter()
                .all(|s| r.assets.iter().any(|a| a.name == *s))
                .then_some(v)
        })
        .max()
}
pub async fn github(http: &Client, address: &str, limit: usize) -> Result<Vec<u8>> {
    let mut url = Url::parse(address)?;
    for _ in 0..5 {
        ensure!(
            safe_url(&url)
                && matches!(
                    url.domain(),
                    Some(
                        "github.com"
                            | "release-assets.githubusercontent.com"
                            | "objects.githubusercontent.com"
                    )
                ),
            "下载地址无效"
        );
        let res = http
            .get(url.clone())
            .timeout(Duration::from_secs(300))
            .send()
            .await
            .context("无法从 GitHub 下载，请检查网络")?;
        if !res.status().is_redirection() {
            return bounded(res, limit).await;
        }
        url = url.join(
            res.headers()
                .get("location")
                .context("重定向缺少地址")?
                .to_str()?,
        )?;
    }
    bail!("重定向过多")
}

// Separate domain and version in the signed message. Never take an executable path or command from the feed.
fn verify(bytes: &[u8], version: &Version, sig: &[u8], public: &str) -> Result<()> {
    let key = VerifyingKey::from_bytes(
        &STANDARD
            .decode(public.trim())?
            .try_into()
            .map_err(|_| anyhow::anyhow!("更新公钥无效"))?,
    )?;
    let signature = Signature::from_slice(&STANDARD.decode(std::str::from_utf8(sig)?.trim())?)?;
    let msg = format!("Animius-Windows-x64:{version}:{}", sha(bytes));
    key.verify_strict(msg.as_bytes(), &signature)
        .context("更新签名校验失败，已阻止安装")
}
pub fn verified_path(dir: &Path, version: &Version, current: &Version) -> Result<PathBuf> {
    ensure!(
        version > current && version.pre.is_empty() && version.build.is_empty(),
        "更新版本无效"
    );
    let name = installer(version);
    let path = dir.join(&name);
    let signature = dir.join(format!("{name}.sig"));
    ensure!(
        path.metadata()?.len() <= MAX as u64 && signature.metadata()?.len() < 1024,
        "安装包无效"
    );
    verify(
        &std::fs::read(&path)?,
        version,
        &std::fs::read(signature)?,
        KEY,
    )?;
    Ok(path)
}
pub async fn check(http: &Client, dir: &Path, current: &Version) -> Result<Option<String>> {
    let url = format!("https://api.github.com/repos/{REPO}/releases?per_page=100");
    let feed = bounded(
        http.get(url).send().await.context("无法连接 GitHub")?,
        8_000_000,
    )
    .await?;
    let Some(v) = newest(serde_json::from_slice(&feed)?, current) else {
        return Ok(None);
    };
    if verified_path(dir, &v, current).is_err() {
        let name = installer(&v);
        let url = format!("https://github.com/{REPO}/releases/download/windows-v{v}/{name}");
        let signature = github(http, &format!("{url}.sig"), 1023).await?;
        let package = github(http, &url, MAX).await?;
        verify(&package, &v, &signature, KEY)?;
        atomic(&dir.join(&name), &package)?;
        atomic(&dir.join(format!("{name}.sig")), &signature)?;
    }
    Ok(Some(v.to_string()))
}

#[cfg(test)]
mod tests {
    use super::*;
    use ed25519_dalek::{Signer, SigningKey};
    #[test]
    fn reject_wrong_version_tampered_bytes_and_wrong_key() {
        let key = SigningKey::generate(&mut aes_gcm::aead::OsRng);
        let pub64 = STANDARD.encode(key.verifying_key().to_bytes());
        let data = b"test package";
        let msg = format!("Animius-Windows-x64:1.4.1:{}", sha(data));
        let sig = STANDARD.encode(key.sign(msg.as_bytes()).to_bytes());
        let v = Version::new(1, 4, 1);
        verify(data, &v, sig.as_bytes(), &pub64).unwrap();
        assert!(verify(b"edited", &v, sig.as_bytes(), &pub64).is_err());
        assert!(verify(data, &Version::new(1, 4, 2), sig.as_bytes(), &pub64).is_err());
        assert!(verify(data, &v, sig.as_bytes(), KEY).is_err());
    }
    #[test]
    fn selects_only_complete_newer_windows_releases() {
        let mut entries = vec![];
        for (tag_name, draft, prerelease, signed) in [
            ("macos-v9.0.0", false, false, true),
            ("windows-v1.5.0", false, false, true),
            ("windows-v1.9.0", false, true, true),
            ("windows-v1.10.0", true, false, true),
            ("windows-v1.8.0", false, false, false),
            ("windows-v1.2.0", false, false, true),
        ] {
            let name = installer(&Version::parse(tag_name.split_once("-v").unwrap().1).unwrap());
            let mut assets = vec![Asset { name: name.clone() }];
            if signed {
                assets.push(Asset {
                    name: format!("{name}.sig"),
                });
            }
            entries.push(Release {
                tag_name: tag_name.into(),
                draft,
                prerelease,
                assets,
            })
        }
        assert_eq!(
            newest(entries, &Version::new(1, 4, 0)),
            Some(Version::new(1, 5, 0))
        );
    }
    #[tokio::test]
    #[ignore = "requires a published signed release"]
    async fn public_update() {
        let dir = tempfile::tempdir().unwrap();
        let current = Version::new(1, 3, 99);
        let found = check(&crate::client().unwrap(), dir.path(), &current)
            .await
            .unwrap()
            .unwrap();
        let version = Version::parse(&found).unwrap();
        let path = verified_path(dir.path(), &version, &current).unwrap();
        println!(
            "verified {found} sha256 {}",
            sha(&std::fs::read(&path).unwrap())
        );
        assert!(verified_path(dir.path(), &version, &version).is_err());
        atomic(&path, b"edited").unwrap();
        assert!(verified_path(dir.path(), &version, &current).is_err());
    }
}
