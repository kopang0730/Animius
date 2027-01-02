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
    let shared = store.snapshot().shared();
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
    assert!(Site::Giri.belongs("/GV120/", "/playGV120-1-2/"));
    assert!(Site::Sili.belongs("/voddetail/id/", "/vodplay/id/1/1/"));
}
