use anyhow::{bail, ensure, Result};
use std::io::Error;
use windows_sys::Win32::Security::Credentials::*;

#[cfg(not(test))]
const TARGET: &str = "com.kopang0730.animius.sync.v1";
#[cfg(test)]
const TARGET: &str = "com.kopang0730.animius.sync.credential-test";

fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain([0]).collect()
}

pub fn read() -> Result<Option<String>> {
    let mut cred = std::ptr::null_mut();
    // CredReadW allocates a single buffer for the credential and its fields.
    unsafe {
        if CredReadW(wide(TARGET).as_ptr(), CRED_TYPE_GENERIC, 0, &mut cred) == 0 {
            if Error::last_os_error().raw_os_error() == Some(1168) {
                return Ok(None);
            }
            bail!("无法读取 Windows 凭据管理器")
        }
        let len = (*cred).CredentialBlobSize as usize;
        let data = if (1..=1024).contains(&len) && !(*cred).CredentialBlob.is_null() {
            std::slice::from_raw_parts((*cred).CredentialBlob, len).to_vec()
        } else {
            vec![]
        };
        CredFree(cred.cast());
        ensure!(!data.is_empty(), "配对凭据损坏");
        Ok(Some(String::from_utf8(data)?))
    }
}
pub fn save(code: &str) -> Result<()> {
    let mut target = wide(TARGET);
    let mut user = wide("Animius");
    let mut bytes = code.as_bytes().to_vec();
    ensure!(!bytes.is_empty() && bytes.len() <= 1024, "配对码长度无效");
    let cred = CREDENTIALW {
        Type: CRED_TYPE_GENERIC,
        TargetName: target.as_mut_ptr(),
        UserName: user.as_mut_ptr(),
        CredentialBlobSize: bytes.len() as u32,
        CredentialBlob: bytes.as_mut_ptr(),
        Persist: CRED_PERSIST_LOCAL_MACHINE,
        ..Default::default()
    };
    // The backing vectors live until the synchronous CredWriteW has copied their data.
    ensure!(
        unsafe { CredWriteW(&cred, 0) } != 0,
        "无法写入 Windows 凭据管理器"
    );
    Ok(())
}
pub fn clear() -> Result<()> {
    if unsafe { CredDeleteW(wide(TARGET).as_ptr(), CRED_TYPE_GENERIC, 0) } == 0 {
        ensure!(
            Error::last_os_error().raw_os_error() == Some(1168),
            "无法移除配对凭据"
        )
    }
    Ok(())
}
#[test]
fn credential_round_trip() {
    let value = "disposable-test-value";
    save(value).unwrap();
    assert_eq!(read().unwrap().as_deref(), Some(value));
    clear().unwrap();
    assert!(read().unwrap().is_none());
}
