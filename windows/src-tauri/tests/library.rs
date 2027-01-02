use animius::{
    catalog::{Episode, Show, Site},
    library::{Account, Library, Store},
};
use base64::{engine::general_purpose::STANDARD, Engine};
fn account(value: u8) -> Account {
    Account::parse(&format!(
        "animius1:example.org:{}",
        STANDARD.encode([value; 32])
    ))
    .unwrap()
}
#[test]
fn protect_local_sources_and_deleted_records() {
    let temp = tempfile::tempdir().unwrap();
    let store = Store::load(temp.path()).unwrap();
    let show = Show {
        id: "/detail/100".into(),
        title: "剧集".into(),
        ..Default::default()
    };
    let ep = Episode {
        id: "/play/100/2/4".into(),
        name: "第4集".into(),
    };
    store.favorite(show.clone(), true).unwrap();
    store.record(&show, &ep, 125000, 1200000).unwrap();
    store
        .favorite(
            Show {
                id: "/GV12/".into(),
                title: "local".into(),
                ..Default::default()
            },
            true,
        )
        .unwrap();
    let shared = store.snapshot().partition(false);
    assert!(store
        .snapshot()
        .partition(true)
        .items
        .contains_key("/GV12/"));
    assert_eq!(shared.items.len(), 1);
    let peer = account(1);
    let mut envelope = peer.seal(&shared).unwrap();
    assert_eq!(peer.open(&envelope).unwrap(), shared);
    assert!(account(2).open(&envelope).is_err());
    envelope[12] ^= 1;
    assert!(peer.open(&envelope).is_err());
    store.favorite(show.clone(), false).unwrap();
    store.forget(show.id.clone()).unwrap();
    store.apply(&shared).unwrap();
    let reopened = Store::load(temp.path()).unwrap();
    assert!(reopened.snapshot().items["/GV12/"].star > 0);
    assert_eq!(reopened.snapshot().items[&show.id].star, 0);
    assert_eq!(reopened.resume(&show.id, &ep.id), 0);
}
#[test]
fn latest_rewind_wins_even_with_missing_duration() {
    let mut old: Library = serde_json::from_value(serde_json::json!({"version":1,"items":{
        "/voddetail/ab/":{"title":"测试","poster":"","star":1,"unstar":0,"cleared":0,
        "episodes":{"/vodplay/ab/2/4/":{"name":"4","at":2,"position":125000,"duration":1200000}}}
    }}))
    .unwrap();
    let mut new = old.clone();
    let p = new
        .items
        .get_mut("/voddetail/ab/")
        .unwrap()
        .episodes
        .get_mut("/vodplay/ab/2/4/")
        .unwrap();
    p.position = 24000;
    p.at = 3;
    p.duration = 0;
    let mut reverse = new.clone();
    reverse.merge(&old);
    old.merge(&new);
    assert_eq!(old, reverse);
    let result = &old.items["/voddetail/ab/"].episodes["/vodplay/ab/2/4/"];
    assert_eq!((result.position, result.duration), (24000, 1200000));
}
#[test]
fn invalid_pairings_and_links() {
    assert!(Account::parse("animius1:localhost:bad").is_err());
    assert!(Site::from_link("https://other.example/detail/123").is_err());
    assert!(!Site::Age.belongs("/detail/123", "/play/1234/1/1"));
    assert!(!Site::Sorani.belongs("/anime/mal/4", "/anime/mal/4/episode/01%2Fbad"));
    assert!(Site::Sorani.belongs(
        "/anime/mal/4",
        "/anime/mal/4/episode/%E7%AC%AC01%E9%9B%86(%E6%9A%82%E7%B9%81)"
    ));
    assert!(Site::Giri.belongs("/GV120/", "/playGV120-1-2/"));
    assert!(Site::Sili.belongs("/voddetail/id/", "/vodplay/id/1/1/"));
}

#[tokio::test]
#[ignore = "launched by node tests/worker.mjs"]
async fn local_worker() -> anyhow::Result<()> {
    let dir = tempfile::tempdir()?;
    let a = Store::load(&dir.path().join("one"))?;
    let b = Store::load(&dir.path().join("two"))?;
    let cert = reqwest::Certificate::from_pem(&std::fs::read(std::env::var("MOCK_CERT")?)?)?;
    let http = reqwest::Client::builder()
        .no_proxy()
        .https_only(true)
        .add_root_certificate(cert)
        .redirect(reqwest::redirect::Policy::none())
        .build()?;
    let mut client = account(42);
    client.host = format!("127.0.0.1:{}", std::env::var("MOCK_PORT")?.parse::<u16>()?);
    let mut wrong = account(41);
    wrong.host.clone_from(&client.host);
    assert!(wrong.exchange(&http, &a).await.is_err());
    let show = Show {
        id: "/detail/100".into(),
        title: "同步测试".into(),
        ..Default::default()
    };
    let ep = Episode {
        id: "/play/100/2/4".into(),
        name: "第4集".into(),
    };
    a.favorite(show.clone(), true)?;
    a.record(&show, &ep, 125000, 1440000)?;
    let sites = [
        ("/GV4/", "/playGV4-1-2/"),
        ("/anime/4", "/watch/a_4"),
        ("/anime/mal/4", "/anime/mal/4/episode/02"),
    ];
    for (path, key) in sites {
        let extra = Show {
            id: path.into(),
            title: "新增".into(),
            ..Default::default()
        };
        a.favorite(extra.clone(), true)?;
        a.record(
            &extra,
            &Episode {
                id: key.into(),
                name: "02".into(),
            },
            48300,
            0,
        )?;
    }
    client.exchange(&http, &a).await?;
    assert_eq!(client.pull(&http).await?.0.items.len(), 1);
    client.exchange(&http, &b).await?;
    assert_eq!(b.resume(&show.id, &ep.id), 125000);
    for (path, key) in sites {
        assert_eq!(b.resume(path, key), 48300);
        assert!(b.snapshot().items[path].star > 0);
        b.forget(path.into())?;
    }
    b.favorite(show.clone(), false)?;
    b.record(&show, &ep, 24000, 0)?;
    client.exchange(&http, &b).await?;
    client.exchange(&http, &a).await?;
    for (path, key) in sites {
        assert_eq!(a.resume(path, key), 0);
    }
    assert_eq!(a.resume(&show.id, &ep.id), 24000);
    assert_eq!(a.snapshot().items[&show.id].star, 0);
    a.forget(show.id.clone())?;
    client.exchange(&http, &a).await?;
    client.exchange(&http, &b).await?;
    assert_eq!(b.resume(&show.id, &ep.id), 0);
    Ok(())
}
