use crate::bounded;
use anyhow::{anyhow, bail, ensure, Context, Result};
use futures_util::{stream, StreamExt, TryStreamExt};
use regex::Regex;
use reqwest::{Client, Url};
use scraper::{ElementRef, Html, Selector};
use serde::{Deserialize, Serialize};
use std::collections::HashSet;

#[derive(Clone, Copy, Serialize, Deserialize, Debug, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum Site {
    Sili,
    Age,
    Giri,
    AnimeX,
    Sorani,
}
#[derive(Clone, Serialize, Deserialize, Default, Debug)]
pub struct Show {
    pub id: String,
    pub title: String,
    #[serde(default)]
    pub poster: String,
    #[serde(default)]
    pub note: String,
    #[serde(default)]
    pub summary: String,
}
#[derive(Clone, Serialize, Deserialize, Debug)]
pub struct Episode {
    pub id: String,
    pub name: String,
}
#[derive(Clone, Serialize, Deserialize, Debug)]
pub struct Details {
    pub show: Show,
    pub tracks: Vec<Vec<Episode>>,
    pub tags: Vec<String>,
}
#[derive(Serialize, Default)]
pub struct Page {
    pub shows: Vec<Show>,
    pub more: bool,
}
#[derive(Deserialize, Default, Clone)]
#[serde(default)]
pub struct Filter {
    pub query: String,
    pub year: String,
    pub area: String,
    pub genre: String,
    pub page: u32,
    pub popular: bool,
}

macro_rules! re {
    ($pat:literal) => {{
        static R: std::sync::LazyLock<Regex> =
            std::sync::LazyLock::new(|| Regex::new($pat).unwrap());
        &*R
    }};
}
fn select<'a>(node: ElementRef<'a>, css: &str) -> Vec<ElementRef<'a>> {
    node.select(&Selector::parse(css).unwrap()).collect()
}
fn attr(node: ElementRef, css: &str, key: &str) -> String {
    select(node, css)
        .first()
        .and_then(|e| e.attr(key))
        .unwrap_or("")
        .to_owned()
}
fn text(e: ElementRef) -> String {
    e.text().collect::<String>().trim().to_owned()
}
fn field(e: ElementRef, css: &str) -> String {
    select(e, css)
        .first()
        .copied()
        .map(text)
        .unwrap_or_default()
}
fn unique(shows: &mut Vec<Show>) {
    let mut ids = HashSet::new();
    shows.retain(|s| !s.title.is_empty() && ids.insert(s.id.clone()));
}
fn all(value: &str) -> &str {
    if value.is_empty() {
        "all"
    } else {
        value
    }
}
fn encode(s: &str) -> String {
    percent_encoding::utf8_percent_encode(s, percent_encoding::NON_ALPHANUMERIC).to_string()
}

fn sorani_label(slug: &str) -> Option<String> {
    if !re!(r"^[a-zA-Z0-9_%()-][a-zA-Z0-9_.%()-]*$").is_match(slug) {
        return None;
    }
    let name = percent_encoding::percent_decode_str(slug)
        .decode_utf8()
        .ok()?;
    if !re!(r"^[A-Za-z0-9_()（）一-鿿-][A-Za-z0-9_(). （）一-鿿-]*$").is_match(&name) {
        return None;
    }
    Some(if name.starts_with('第') {
        name.into_owned()
    } else {
        format!("第{name}集")
    })
}

impl Site {
    pub fn legacy(self) -> bool {
        matches!(self, Self::Sili | Self::Age)
    }
    pub fn native(self) -> bool {
        matches!(self, Self::Sili | Self::Age | Self::Giri)
    }
    pub fn origin(self) -> &'static str {
        match self {
            Self::Sili => "https://www.silisili.link",
            Self::Age => "https://www.agedm.io",
            Self::Giri => "https://bg.girigirilove.com",
            Self::AnimeX => "https://animex.wang",
            Self::Sorani => "https://www.sorani.net",
        }
    }
    pub fn identify(id: &str) -> Result<Self> {
        ensure!(id.len() < 200, "番剧链接过长");
        if re!(r"^/voddetail/[a-zA-Z0-9_-]+/$").is_match(id) {
            Ok(Self::Sili)
        } else if re!(r"^/detail/[0-9]+$").is_match(id) {
            Ok(Self::Age)
        } else if re!(r"^/GV[0-9]+/$").is_match(id) {
            Ok(Self::Giri)
        } else if re!(r"^/anime/[0-9]+$").is_match(id) {
            Ok(Self::AnimeX)
        } else if re!(r"^/anime/mal/[0-9]+$").is_match(id) {
            Ok(Self::Sorani)
        } else {
            bail!("无效的番剧详情链接")
        }
    }
    pub fn belongs(self, id: &str, ep: &str) -> bool {
        if Self::identify(id).ok() != Some(self) || ep.len() >= 256 {
            return false;
        }
        let suffix = id.trim_end_matches('/').rsplit('/').next().unwrap_or("");
        match self {
            Self::Sili => ep
                .strip_prefix(&format!("/vodplay/{suffix}/"))
                .is_some_and(|s| re!(r"^[0-9]+/[0-9]+/$").is_match(s)),
            Self::Age => ep
                .strip_prefix(&format!("/play/{suffix}/"))
                .is_some_and(|s| re!(r"^[0-9]+/[0-9]+$").is_match(s)),
            Self::Giri => ep
                .strip_prefix(&format!("/play{suffix}-"))
                .is_some_and(|s| re!(r"^[0-9]+-[0-9]+/$").is_match(s)),
            Self::AnimeX => re!(r"^/watch/[A-Za-z0-9_-]+$").is_match(ep),
            Self::Sorani => ep
                .strip_prefix(&format!("{id}/episode/"))
                .and_then(sorani_label)
                .is_some(),
        }
    }
    fn path(self, raw: &str) -> Option<String> {
        let mut url = Url::parse(self.origin()).ok()?.join(raw).ok()?;
        // AGE emits absolute HTTP links. Only keep validated paths, always load over HTTPS.
        if self == Self::Age && url.scheme() == "http" {
            url.set_scheme("https").ok()?;
        }
        if url.origin().ascii_serialization() != self.origin()
            || url.username() != ""
            || url.password().is_some()
        {
            return None;
        }
        let mut path = url.path().to_string();
        if self == Self::Sili && !path.ends_with('/') {
            path.push('/')
        }
        Some(path)
    }
    pub fn from_link(raw: &str) -> Result<Show> {
        let url = Url::parse(raw)?;
        let site = Self::identify(url.path())?;
        let id = site.path(raw).context("链接域名与片源不符")?;
        Ok(Show {
            id,
            ..Default::default()
        })
    }
    fn cover(self, raw: &str) -> String {
        let raw = raw
            .split_once("url(")
            .map(|(_, s)| {
                s.split(')')
                    .next()
                    .unwrap_or("")
                    .trim_matches(&['\'', '"', ' '][..])
            })
            .unwrap_or(raw);
        let Some(part) = raw.split_whitespace().next() else {
            return String::new();
        };
        let Ok(mut image) = Url::parse(self.origin()).unwrap().join(part) else {
            return String::new();
        };
        if image.scheme() == "http" {
            let _ = image.set_scheme("https");
        }
        if safe_url(&image) {
            image.into()
        } else {
            String::new()
        }
    }
    async fn fetch(self, http: &Client, path: &str) -> Result<String> {
        let mut get = http.get(format!("{}{path}", self.origin()));
        if self == Self::Sili {
            get = get.header("Cookie", "silisili=on;path=/;max-age=86400");
        }
        let mut response = get
            .try_clone()
            .unwrap()
            .send()
            .await
            .context("暂时无法访问片源，请切换或重试")?;
        if matches!(response.status().as_u16(), 500 | 502 | 503 | 504)
            && !response.headers().contains_key("retry-after")
        {
            tokio::time::sleep(std::time::Duration::from_millis(750)).await;
            response = get.send().await?;
        }
        Ok(String::from_utf8_lossy(&bounded(response, 8_000_000).await?).into_owned())
    }

    fn path_for(self, f: &Filter) -> Result<String> {
        let p = f.page.max(1);
        ensure!(
            p <= 10000
                && f.query.chars().count() <= 160
                && (f.year.is_empty() || re!(r"^[12][0-9]{3}$").is_match(&f.year))
                && [&f.area, &f.genre]
                    .iter()
                    .all(|s| s.len() < 30 && s.chars().all(char::is_alphanumeric)),
            "请检查筛选条件"
        );
        let q = encode(&f.query);
        let y = &f.year;
        let g = &f.genre;
        let a = f.area.as_str();
        Ok(match self {
            Self::Sili => {
                if f.popular {
                    return Ok("/".into());
                }
                let mut s = format!("/vodsearch{q}/");
                if !a.is_empty() {
                    s += &format!("area/{a}/")
                }
                if !g.is_empty() {
                    s += &format!("class/{g}/")
                }
                s += &format!("page/{p}/");
                if !y.is_empty() {
                    s += &format!("year/{y}/")
                }
                s
            }
            Self::Age if f.popular => "/".to_string(),
            Self::Age if !q.is_empty() => format!("/search?query={q}&page={p}"),
            Self::Age => {
                let (kind, genre) = if matches!(g.as_str(), "TV" | "剧场版") {
                    (g.as_str(), "all")
                } else {
                    ("all", all(g))
                };
                let region = if a == "中国大陆" {
                    "中国"
                } else {
                    all(a)
                };
                format!(
                    "/catalog/{kind}-{}-all-{genre}-all-time-{p}-{region}-all-all",
                    all(y)
                )
            }
            Self::Giri if f.popular => "/show/2--hits---------/".into(),
            Self::Giri => format!(
                "/show/2---{g}-----{}---{y}/",
                if p == 1 { String::new() } else { p.to_string() }
            ),
            Self::AnimeX if !q.is_empty() => format!("/search?q={q}&page={p}"),
            Self::AnimeX => {
                let region = match a {
                    "日本" => "/jp",
                    "中国大陆" => "/cn",
                    "欧美" => "/west",
                    _ => "",
                };
                let mut s = format!("/anime{region}?page={p}");
                if !g.is_empty() {
                    s += &format!("&genre={}", if g == "爱情" { "恋爱" } else { g.as_str() })
                }
                if !y.is_empty() {
                    s += &format!("&year={y}")
                }
                if f.popular {
                    s += "&sort=plays"
                }
                s
            }
            Self::Sorani => "/".to_string(),
        })
    }

    pub async fn browse(self, http: &Client, f: Filter) -> Result<Page> {
        let html = self.fetch(http, &self.path_for(&f)?).await?;
        let mut page = self.parse_page(&html, &f)?;
        if !f.query.is_empty()
            && matches!(self, Self::Age | Self::AnimeX)
            && (!f.area.is_empty() || !f.genre.is_empty())
        {
            let area = if self == Self::Age && f.area == "中国大陆" {
                "中国"
            } else {
                &f.area
            };
            let genre = if self == Self::AnimeX && f.genre == "爱情" {
                "恋爱"
            } else {
                &f.genre
            };
            page.shows = stream::iter(page.shows)
                .map(|s| async move {
                    let details = self.details(http, s).await?;
                    let country = details.tags.first().map(String::as_str).unwrap_or_default();
                    let accepted = (area.is_empty() || country == area)
                        && (genre.is_empty() || details.tags.iter().any(|t| t.contains(genre)));
                    Ok::<_, anyhow::Error>(accepted.then_some(details.show))
                })
                .buffered(4)
                .try_collect::<Vec<_>>()
                .await?
                .into_iter()
                .flatten()
                .collect();
        }
        Ok(page)
    }

    fn parse_page(self, html: &str, f: &Filter) -> Result<Page> {
        if self == Self::Sorani {
            let mut rows = sora(html, f)?.into_iter().map(|(_, s)| s).collect();
            unique(&mut rows);
            return Ok(Page {
                shows: rows,
                more: false,
            });
        }
        let doc = Html::parse_document(html);
        let root = doc.root_element();
        let css = match self {
            Self::Sili if f.popular => "div.list-box",
            Self::Sili => "article.post-list",
            Self::Age if f.popular => ".recommend_list .video_item",
            Self::Age => ".cata_video_item",
            Self::Giri => "a.public-list-exp",
            Self::AnimeX => "article.anime-card a",
            _ => unreachable!(),
        };
        let mut shows = Vec::new();
        for el in select(root, css) {
            let (raw, name, image, note, summary) = match self {
                Self::Sili if f.popular => (
                    attr(el, "a", "href"),
                    field(el, ".card-right-avatar-name")
                        .split('|')
                        .next()
                        .unwrap_or("")
                        .trim()
                        .to_owned(),
                    attr(el, "img", "data-url"),
                    String::new(),
                    String::new(),
                ),
                Self::Sili => (
                    attr(el, ".search-image a", "href"),
                    attr(el, ".search-image a", "title"),
                    attr(el, ".search-image img", "srcset"),
                    field(el, ".entry-meta")
                        .split('/')
                        .rev()
                        .take(2)
                        .map(str::trim)
                        .collect::<Vec<_>>()
                        .join(" · "),
                    field(el, ".entry-summary p"),
                ),
                Self::Age => {
                    let link = "a[href*='/detail/']";
                    let mut name = attr(el, link, "title");
                    if name.is_empty() {
                        name = field(el, link);
                    }
                    let meta = select(el, ".video_detail_info")
                        .iter()
                        .map(|e| text(*e))
                        .collect::<Vec<_>>()
                        .join(" ");
                    let stamp = re!(r"[12][0-9]{3}-")
                        .find(&meta)
                        .map(|m| &m.as_str()[..4])
                        .unwrap_or("");
                    (
                        attr(el, link, "href"),
                        name,
                        attr(el, "img", "data-original"),
                        format!("{} {}", stamp, field(el, ".video_play_status"))
                            .trim()
                            .to_owned(),
                        String::new(),
                    )
                }
                _ => (
                    el.attr("href").unwrap_or("").into(),
                    el.attr("title").unwrap_or("").into(),
                    attr(
                        el,
                        "img",
                        if self == Self::Giri {
                            "data-src"
                        } else {
                            "src"
                        },
                    ),
                    select(el, ".badge-ep,.card-meta,.public-list-prb")
                        .into_iter()
                        .map(text)
                        .collect::<Vec<_>>()
                        .join(" · "),
                    String::new(),
                ),
            };
            let Some(id) = self.path(&raw) else { continue };
            if Self::identify(&id).ok() != Some(self) {
                continue;
            }
            if self == Self::Giri && !name.to_lowercase().contains(&f.query.to_lowercase()) {
                continue;
            }
            if !f.query.is_empty()
                && matches!(self, Self::Age | Self::AnimeX)
                && !note.contains(&f.year)
            {
                continue;
            }
            shows.push(Show {
                id,
                title: name,
                poster: self.cover(&image),
                note,
                summary,
            });
        }
        unique(&mut shows);
        let p = f.page.max(1) + 1;
        let more = !f.popular
            && select(
                root,
                "ul.list-page a,.common_pagination a,.page-btn a,a.page-link",
            )
            .iter()
            .any(|e| {
                let href = e.attr("href").unwrap_or("");
                match self {
                    Self::Sili => href.contains(&format!("/page/{p}/")),
                    Self::Age if f.query.is_empty() => href.contains(&format!("-time-{p}-")),
                    Self::Giri => href.contains(&format!("-----{p}---")),
                    _ => href.split(['?', '&']).any(|s| s == format!("page={p}")),
                }
            });
        ensure!(
            !shows.is_empty()
                || (!f.popular
                    && (!select(
                        root,
                        ".page-whole,h3.page-title,.container,.main-view,.cata_video_item"
                    )
                    .is_empty()
                        || (self == Self::Age && html.contains("AGE动漫")))),
            "片源页面暂时无法读取，请稍后重试"
        );
        Ok(Page { shows, more })
    }

    pub async fn details(self, http: &Client, show: Show) -> Result<Details> {
        ensure!(Self::identify(&show.id)? == self, "链接与片源不符");
        let html = self.fetch(http, &show.id).await?;
        self.parse_details(&html, show)
    }
    pub fn parse_details(self, html: &str, mut show: Show) -> Result<Details> {
        let doc = Html::parse_document(html);
        let root = doc.root_element();
        let (title, pic, img, summary, tags, rows, links) = match self {
            Self::Sili => (
                "h1.entry-title",
                ".v_sd_l img",
                "src",
                "div.v_cont",
                "p.data a[href^='/vodsearch']",
                "div.play-pannel-list",
                "li > a",
            ),
            Self::Age => (
                "h2.video_detail_title",
                ".video_detail_cover img",
                "data-original",
                ".video_detail_desc",
                ".detail_imform_list li .detail_imform_value",
                ".video_detail_playlist_wrapper .tab-pane[id$='m3u8']",
                "a[href]",
            ),
            Self::Giri => (
                ".vod-detail h3",
                ".detail-pic img",
                "data-src",
                "#height_limit",
                ".vod-detail .slide-info a[href^='/show/']",
                ".anthology-list ul",
                "li a[href]",
            ),
            Self::AnimeX => (
                "h1",
                "img.detail-poster",
                "src",
                ".detail-synopsis",
                ".detail-eyebrow-link,.detail-genre-chip",
                "body",
                "a.ep-btn[href]",
            ),
            Self::Sorani => (
                "h1",
                "meta[property='og:image']",
                "content",
                "meta[name=description]",
                "meta[name=keywords]",
                "body",
                "a[href*='/episode/']",
            ),
        };
        let name = select(root, title)
            .first()
            .and_then(|e| {
                e.children()
                    .find_map(|v| v.value().as_text().map(|t| t.trim().to_owned()))
            })
            .unwrap_or_default();
        ensure!(!name.is_empty(), "未读到番剧详情");
        show.title = name;
        let cover = self.cover(&attr(root, pic, img));
        if !cover.is_empty() {
            show.poster = cover
        }
        let desc = if self == Self::Sorani {
            attr(root, summary, "content")
        } else if self == Self::Sili {
            select(root, summary)
                .iter()
                .flat_map(|v| v.children())
                .filter_map(|n| n.value().as_text().map(|v| v.trim()))
                .max_by_key(|s| s.len())
                .unwrap_or("")
                .to_owned()
        } else {
            field(root, summary)
        };
        if !desc.is_empty() {
            show.summary = desc
        }
        let tags = select(root, tags).into_iter().map(text).collect::<Vec<_>>();
        let mut seen = HashSet::new();
        let mut tracks = Vec::new();
        for group in select(root, rows) {
            let mut episodes = Vec::new();
            for a in select(group, links) {
                let Some(id) = self.path(a.attr("href").unwrap_or("")) else {
                    continue;
                };
                if !self.belongs(&show.id, &id) || !seen.insert(id.clone()) {
                    continue;
                }
                let mut name = text(a);
                if self == Self::Sorani {
                    name = sorani_label(id.rsplit('/').next().unwrap()).unwrap_or_default()
                }
                if name.is_empty() {
                    name = format!("第{}集", episodes.len() + 1)
                }
                episodes.push(Episode { id, name });
            }
            if !episodes.is_empty() {
                tracks.push(episodes)
            }
        }
        if self == Self::Sili {
            if let Some(index) = tracks
                .iter()
                .position(|t| t.iter().map(|e| &e.name).collect::<HashSet<_>>().len() == t.len())
            {
                let track = tracks.remove(index);
                tracks.insert(0, track);
            }
        }
        Ok(Details { show, tracks, tags })
    }

    pub async fn schedule(self, http: &Client) -> Result<Vec<Vec<Show>>> {
        let path = match self {
            Self::AnimeX => "/schedule",
            Self::Sorani => "/anime/schedule",
            _ => "/",
        };
        let html = self.fetch(http, path).await?;
        let mut days = vec![Vec::new(); 7];
        if self == Self::Sorani {
            for (day, item) in sora(&html, &Filter::default())? {
                if let Some(n @ 1..=7) = day {
                    days[n % 7].push(item)
                }
            }
        } else {
            let doc = Html::parse_document(&html);
            let root = doc.root_element();
            for (day, items) in days.iter_mut().enumerate() {
                let n = if day == 0 { 7 } else { day };
                let rows = match self {
                    Self::Sili => select(root, "div.week_item ul.tab-content")
                        .get(day)
                        .map(|el| select(*el, "li.bangumi-item"))
                        .unwrap_or_default(),
                    Self::Age => select(root, &format!("#week-{day}-pane li")),
                    Self::Giri => select(root, &format!("#week-module-{n} .public-list-box")),
                    Self::AnimeX => select(root, ".sched-day-card")
                        .into_iter()
                        .filter(|row| {
                            field(*row, ".sched-day-title").starts_with(
                                ["周日", "周一", "周二", "周三", "周四", "周五", "周六"][day],
                            )
                        })
                        .flat_map(|row| select(row, ".sched-item"))
                        .collect(),
                    _ => unreachable!(),
                };
                for row in rows {
                    let (css, img, key) = match self {
                        Self::Sili => ("a.item-cover", "span[style]", "style"),
                        Self::Age => ("a[href*='/detail/']", "img", "data-original"),
                        Self::Giri => ("a.public-list-exp", "img", "data-src"),
                        _ => ("a.sched-item-thumb", "img", "src"),
                    };
                    let Some(id) = self.path(&attr(row, css, "href")) else {
                        continue;
                    };
                    if Self::identify(&id).ok() != Some(self) {
                        continue;
                    }
                    let mut title = attr(row, css, "title");
                    if title.is_empty() {
                        title = field(row, css);
                    }
                    items.push(Show {
                        id,
                        title,
                        poster: self.cover(&attr(row, img, key)),
                        note: field(row, ".title_sub,.num,.public-list-prb,.sched-ep-cta"),
                        summary: String::new(),
                    });
                }
                unique(items)
            }
        }
        ensure!(days.iter().any(|d| !d.is_empty()), "暂时无法读取时间表");
        Ok(days)
    }
}

fn sora(html: &str, f: &Filter) -> Result<Vec<(Option<usize>, Show)>> {
    let mut items = Vec::new();
    let mut loaded = false;
    for part in html.split("{id:").skip(1) {
        let Some((num, _)) = part.split_once(",title:") else {
            continue;
        };
        if num.parse::<u64>().is_err() {
            continue;
        }
        let data = part.chars().take(8000).collect::<String>();
        let mut map = std::collections::HashMap::new();
        for cap in re!(r#",(title|categoryName|cover|area|tags|updateWeekday|year):("(?:[^"\\]|\\.)*"|[0-9]+|null)"#).captures_iter(&data){
            let value=serde_json::from_str::<String>(&cap[2]).unwrap_or_else(|_|cap[2].to_string());
            map.insert(cap[1].to_owned(),value);if &cap[1]=="year"{break}
        }
        let val = |k: &str| map.get(k).map(String::as_str).unwrap_or("");
        let title = val("title");
        let category = val("categoryName");
        let year = val("year");
        let poster = Site::Sorani.cover(val("cover"));
        if category.is_empty() || poster.is_empty() || title.is_empty() {
            continue;
        }
        loaded = true;
        let genre = match f.genre.as_str() {
            "爱情" => "恋爱",
            "TV" => "TV番剧",
            "剧场版" => "剧场动画",
            s => s,
        };
        if !f.area.is_empty()
            && val("area") != f.area
            && !(f.area == "中国大陆" && val("area") == "中国")
        {
            continue;
        }
        if (!f.year.is_empty() && year != f.year)
            || (!genre.is_empty()
                && category != genre
                && !val("tags").split(',').any(|v| v == genre))
            || !title.to_lowercase().contains(&f.query.to_lowercase())
        {
            continue;
        }
        items.push((
            val("updateWeekday").parse().ok(),
            Show {
                id: format!("/anime/mal/{num}"),
                title: title.into(),
                poster,
                note: format!("{year} · {category}"),
                summary: String::new(),
            },
        ))
    }
    ensure!(loaded, "无法读取青空次元的公开目录");
    Ok(items)
}
pub fn safe_url(url: &Url) -> bool {
    url.scheme() == "https"
        && url.domain().is_some_and(|d| {
            d.contains('.') && !d.ends_with(".local") && !d.ends_with(".localhost")
        })
        && url.username().is_empty()
        && url.password().is_none()
        && url.port().is_none()
}

use base64::{engine::general_purpose::STANDARD, Engine};
const NO_STREAM: &str = "这条线路暂时无法播放，请切换线路或在原站观看";
impl Site {
    pub async fn stream(self, http: &Client, id: &str, episode: &str) -> Result<Url> {
        ensure!(self.belongs(id, episode), "无效的剧集");
        let url = match self {
            Self::Giri => giri_url(&self.fetch(http, episode).await?, episode)?,
            Self::Sili => {
                let res = http
                    .post(format!("{}{episode}", self.origin()))
                    .header(
                        "Content-Type",
                        "application/x-www-form-urlencoded; charset=UTF-8",
                    )
                    .body("player=sili")
                    .send()
                    .await?;
                sili_url(&bounded(res, 512_000).await?)?
            }
            Self::Age => {
                let html = self.fetch(http, episode).await?;
                let src = attr(
                    Html::parse_document(&html).root_element(),
                    "iframe#iframeForVideo",
                    "src",
                );
                let frame = Url::parse(&src).context(NO_STREAM)?;
                ensure!(
                    matches!(
                        frame.domain(),
                        Some("m3u8.wuzhoupai.com" | "yyds.wuzhoupai.com")
                    ) && frame.scheme() == "https"
                        && frame.username().is_empty()
                        && frame.password().is_none()
                        && matches!(frame.port(), None | Some(8443)),
                    NO_STREAM
                );
                let res = http
                    .get(frame)
                    .header("Referer", format!("{}/", self.origin()))
                    .send()
                    .await?;
                let page = String::from_utf8(bounded(res, 2_000_000).await?)?;
                let link = re!(r#"var\s+Vurl\s*=\s*"(https://[^"]+)""#)
                    .captures(&page)
                    .context(NO_STREAM)?;
                Url::parse(&link[1])?
            }
            _ => bail!("该片源请在原站观看"),
        };
        ensure!(safe_url(&url) && url.as_str().len() < 16384, NO_STREAM);
        Ok(url)
    }
}
fn giri_url(html: &str, episode: &str) -> Result<Url> {
    #[derive(Deserialize)]
    struct Listing {
        flag: String,
        id: String,
        url: String,
        sid: u32,
        nid: u32,
        points: u32,
        trysee: u32,
    }
    let doc = Html::parse_document(html);
    for el in select(
        doc.root_element(),
        ".player-box .player-left script:not([src])",
    ) {
        let script = text(el);
        if !script.starts_with("var player_") {
            continue;
        }
        let (Some(start), Some(end)) = (script.find('{'), script.rfind('}')) else {
            continue;
        };
        if start >= end {
            continue;
        }
        let Ok(item) = serde_json::from_str::<Listing>(&script[start..=end]) else {
            continue;
        };
        if item.flag != "play"
            || item.points != 0
            || item.trysee != 0
            || item.url.len() > 16384
            || format!("/playGV{}-{}-{}/", item.id, item.sid, item.nid) != episode
        {
            continue;
        }
        let bytes = STANDARD.decode(item.url)?;
        let url = Url::parse(&percent_encoding::percent_decode(&bytes).decode_utf8()?)?;
        let allowed = match url.domain() {
            Some("akua.girigirilove.com") => url.path().ends_with(".m3u8"),
            Some("ana.girigirilove.com" | "asuna.girigirilove.com") => url.path().ends_with(".mp4"),
            _ => false,
        };
        if allowed && safe_url(&url) && url.query().is_none() && url.fragment().is_none() {
            return Ok(url);
        }
    }
    bail!(NO_STREAM)
}

// Same metadata response format as AnimiusCore.PlayerResponse and Android's SilisiliSource.
fn sili_url(bytes: &[u8]) -> Result<Url> {
    use cbc::cipher::{block_padding::Pkcs7, BlockDecryptMut, KeyIvInit};
    use md5::{Digest, Md5};
    let data = std::str::from_utf8(bytes)?.trim();
    let json = if data.starts_with('{') {
        data.as_bytes().to_vec()
    } else {
        let (prefix, rest) = data.split_at_checked(9).context(NO_STREAM)?;
        let hex = format!("{:x}", Md5::digest(prefix.as_bytes()));
        let (iv, key) = hex.as_bytes().split_at(16);
        cbc::Decryptor::<aes_gcm::aes::Aes128>::new_from_slices(key, iv)
            .ok()
            .context(NO_STREAM)?
            .decrypt_padded_vec_mut::<Pkcs7>(&STANDARD.decode(rest)?)
            .map_err(|_| anyhow!(NO_STREAM))?
    };
    #[derive(Deserialize)]
    struct Response {
        url: String,
    }
    let record: Response = serde_json::from_slice(&json).context(NO_STREAM)?;
    Url::parse(&record.url).context(NO_STREAM)
}
