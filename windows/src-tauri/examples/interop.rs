//! Disposable in-memory wire compatibility test with the Swift and Kotlin clients.
use animius::{
    catalog::{Episode, Show},
    library::{Account, Store},
};
use base64::{engine::general_purpose::STANDARD, Engine};
fn main() -> anyhow::Result<()> {
    let mut lines = std::io::stdin().lines();
    let peer = Account::parse(&lines.next().unwrap()?)?;
    let bytes = STANDARD.decode(lines.next().unwrap()?)?;
    let incoming = peer.open(&bytes)?;
    let temp = tempfile::tempdir()?;
    let store = Store::load(temp.path())?;
    store.apply(&incoming)?;
    assert_eq!(incoming.partition(true).items.len(), 3);
    for (path, show) in incoming.partition(true).items {
        let (key, p) = show.episodes.first_key_value().unwrap();
        assert_eq!(p.duration, 1400000);
        assert_eq!(
            store.resume(&path, key),
            if show.unstar == 50 { 33000 } else { 96500 }
        );
    }
    let age = Show {
        id: "/detail/100".into(),
        title: "同步测试".into(),
        ..Default::default()
    };
    let sili = Show {
        id: "/voddetail/test/".into(),
        title: "跨端续播".into(),
        ..Default::default()
    };
    let ep = "/play/100/2/4";
    if std::env::args().nth(1).as_deref() == Some("receive") {
        assert_eq!(store.resume(&age.id, ep), 125_000);
        assert!(incoming.items[&age.id].star > 0);
        store.favorite(sili.clone(), true)?;
        store.record(
            &sili,
            &Episode {
                id: "/vodplay/test/3/7/".into(),
                name: "第七集".into(),
            },
            93_500,
            1200000,
        )?;
    } else {
        assert_eq!(store.resume(&age.id, ep), 24_000);
        assert_eq!(incoming.items[&age.id].star, 0);
        store.forget(age.id.clone())?;
        store.apply(&incoming)?;
        assert_eq!(store.resume(&age.id, ep), 0);
    }
    println!("{}", STANDARD.encode(peer.seal(&store.snapshot())?));
    Ok(())
}
