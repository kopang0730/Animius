use animius::catalog::{Filter, Site};
#[tokio::test]
#[ignore = "contacts public catalogs, fetches metadata only"]
async fn live_catalogs() {
    let http = animius::client().unwrap();
    let mut ok = 0;
    for s in [
        Site::Sili,
        Site::Age,
        Site::Giri,
        Site::AnimeX,
        Site::Sorani,
    ] {
        let result = async {
            let filter = Filter {
                area: "日本".into(),
                ..Default::default()
            };
            let q = match s {
                Site::Sorani => filter,
                Site::Giri => Filter {
                    year: "2024".into(),
                    genre: "奇幻".into(),
                    ..filter
                },
                _ => Filter {
                    query: "葬送的芙莉莲".into(),
                    ..filter
                },
            };
            let page = s.browse(&http, q).await?;
            let pop = s
                .browse(
                    &http,
                    Filter {
                        popular: true,
                        ..Default::default()
                    },
                )
                .await?;
            let days = s.schedule(&http).await?;
            eprintln!(
                "{s:?} results={} popular={} schedule={}",
                page.shows.len(),
                pop.shows.len(),
                days.iter().map(Vec::len).sum::<usize>()
            );
            let show = page
                .shows
                .first()
                .ok_or(anyhow::anyhow!("empty results"))?
                .clone();
            let details = s.details(&http, show).await?;
            eprintln!(
                "{} {} tracks={} tags={:?}",
                details.show.id,
                details.show.title,
                details.tracks.len(),
                details.tags
            );
            anyhow::ensure!(!pop.shows.is_empty() && !details.tracks.is_empty());
            if s.native() {
                let mut valid = false;
                for line in details.tracks.iter().take(5) {
                    match s.stream(&http, &details.show.id, &line[0].id).await {
                        Ok(url) => {
                            eprintln!("{} → {:?}", line[0].id, url.domain());
                            valid = true;
                            break;
                        }
                        Err(e) => eprintln!("{} {}", line[0].id, e),
                    }
                }
                anyhow::ensure!(valid);
            }
            Ok::<_, anyhow::Error>(())
        }
        .await;
        if let Err(e) = result {
            eprintln!("{s:?}: {e}")
        } else {
            ok += 1
        }
    }
    assert_eq!(ok, 5);
}
