//! Keeps an extension loaded between operations, as Mihon keeps a source's
//! instance for as long as the app runs. Sources remember things in memory:
//! MangaCloud when it last passed its site check, Comix its signing key. A
//! fresh VM per operation forgot them, so MangaCloud asked for its check on
//! every screen and Comix fetched its key again for each one.
//!
//! A kept source is reused while its extension, settings and device context
//! are the same, and only after an operation that ended normally or with an
//! exception the extension threw (its `finally` blocks ran, so its locks are
//! free). A runtime stop (missing API, execution limit, panic) discards it.
//! When a reused source stops on AniNext's side (a missing API or a runtime
//! gap), the same operation runs once more on a freshly loaded source, so a
//! fault in reuse never needs a manual retry.
//!
//! VMs are not `Send`, so every kept source lives on a worker thread of its
//! own and each of its operations runs there: one that waits for its website
//! holds up no other source. Cold bulk searches can run independently
//! on their caller threads. Unattended runs (Check sources, the catalog check) do not
//! ask to keep sources.

use super::{
    browser_compat, cache_trim, check_command, connect, diagnostics, locale_compat, open, perform,
    prepare, Command, Opened, BUDGET,
};
use dexvm::keiyoushi::{HttpData, HttpResp, Keiyoushi, Source};
use serde_json::Value;
use std::collections::hash_map::DefaultHasher;
use std::collections::BTreeMap;
use std::hash::{Hash, Hasher};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::rc::Rc;
use std::sync::{mpsc, Mutex, PoisonError};
use std::time::{Duration, Instant};

/// Sources kept at once (each holds its extension's heap), and their threads.
const KEPT: usize = 3;
/// A source unused this long is released.
const IDLE: Duration = Duration::from_secs(600);

struct Kept {
    ext: Keiyoushi,
    opened: Opened,
    /// The extension, source and settings identity it was built for.
    slot: u64,
    /// `slot` plus the settings and device context it was built with.
    key: u64,
    used: Instant,
    source_id: Option<String>,
}

pub(super) struct Sessions {
    kept: Vec<Kept>,
    /// Sources this thread may keep.
    room: usize,
    /// Operations a reused source failed and a fresh one ran again.
    retried: usize,
}
impl Default for Sessions {
    fn default() -> Self {
        Self {
            kept: vec![],
            room: KEPT,
            retried: 0,
        }
    }
}

type Job = Box<dyn FnOnce(&mut Sessions) + Send>;

/// One session thread, as seen from outside. Each keeps one source, so a
/// website that lets its source wait never holds up another source.
struct Lane {
    jobs: Option<mpsc::Sender<Job>>,
    /// The source whose operation it was given last, and the one it keeps.
    given: Option<String>,
    kept: Option<String>,
    waiting: usize,
    used: Option<Instant>,
}
impl Lane {
    const EMPTY: Self = Self {
        jobs: None,
        given: None,
        kept: None,
        waiting: 0,
        used: None,
    };
    fn has(&self, id: &str) -> bool {
        self.kept.as_deref() == Some(id) || self.waiting > 0 && self.given.as_deref() == Some(id)
    }
    fn send(&mut self, number: usize, job: Job) -> bool {
        let jobs = self.jobs.get_or_insert_with(|| {
            let (sender, receiver) = mpsc::channel::<Job>();
            // Extensions run deep call chains; give them a main thread's stack.
            let spawned = std::thread::Builder::new()
                .name(format!("manga-runtime-sessions-{number}"))
                .stack_size(16 << 20)
                .spawn(move || serve(&receiver));
            drop(spawned);
            sender
        });
        jobs.send(job).is_ok()
    }
}
static LANES: Mutex<[Lane; KEPT]> = Mutex::new([Lane::EMPTY; KEPT]);
fn lanes() -> std::sync::MutexGuard<'static, [Lane; KEPT]> {
    LANES.lock().unwrap_or_else(PoisonError::into_inner)
}

/// The thread for a source's next operation: the one that keeps it, else a
/// free one, the longest unused first.
fn lane_for(lanes: &[Lane], source: Option<&str>) -> usize {
    if let Some(index) = source.and_then(|id| lanes.iter().position(|lane| lane.has(id))) {
        return index;
    }
    lanes
        .iter()
        .enumerate()
        .min_by_key(|(_, lane)| (lane.waiting, lane.used))
        .map_or(0, |(index, _)| index)
}

// A routing hint only. The worker still validates the full source identity.
// Looking up a cold source must not wait for another source's network I/O.
pub(super) fn is_warm(source_id: &str) -> bool {
    lanes().iter().any(|lane| {
        lane.kept.as_deref() == Some(source_id)
            && lane.used.is_some_and(|used| used.elapsed() < IDLE)
    })
}

fn serve(receiver: &mpsc::Receiver<Job>) {
    let mut sessions = Sessions {
        room: 1,
        ..Sessions::default()
    };
    loop {
        match receiver.recv_timeout(Duration::from_secs(60)) {
            Ok(job) => {
                // A job catches its own panics; this only keeps the thread.
                if catch_unwind(AssertUnwindSafe(|| job(&mut sessions))).is_err() {
                    sessions.kept.clear();
                }
            }
            Err(mpsc::RecvTimeoutError::Timeout) => {}
            Err(mpsc::RecvTimeoutError::Disconnected) => return,
        }
        sessions.kept.retain(|kept| kept.used.elapsed() < IDLE);
    }
}

/// Runs a source's `job` on its session thread and waits for its answer;
/// `None` when that thread could not take it.
pub(super) fn on_worker<R: Send + 'static>(
    source: Option<String>,
    job: impl FnOnce(&mut Sessions) -> R + Send + 'static,
) -> Option<R> {
    let (answer, receiver) = mpsc::sync_channel(1);
    {
        let mut lanes = lanes();
        let index = lane_for(lanes.as_slice(), source.as_deref());
        let job: Job = Box::new(move |sessions| {
            // Also when the job panics: the thread is free again either way.
            let result = catch_unwind(AssertUnwindSafe(|| job(sessions)));
            if result.is_err() {
                sessions.kept.clear();
            }
            note(index, sessions, true);
            if let Ok(result) = result {
                let _ = answer.send(result);
            }
        });
        let lane = &mut lanes[index];
        if !lane.send(index, job) {
            lane.jobs = None;
            return None;
        }
        lane.given = source;
        lane.waiting += 1;
        lane.used = Some(Instant::now());
    }
    receiver.recv().ok()
}

/// Notes what a thread keeps now.
fn note(index: usize, sessions: &Sessions, finished: bool) {
    let mut lanes = lanes();
    let lane = &mut lanes[index];
    lane.kept = sessions
        .kept
        .first()
        .and_then(|kept| kept.source_id.clone());
    if finished {
        lane.waiting = lane.waiting.saturating_sub(1);
        lane.used = Some(Instant::now());
    }
}

/// Releases one source, or all of them on reset or memory pressure. Each
/// thread performs the release after any operation in progress.
pub(super) fn release(source_id: Option<String>) {
    let mut lanes = lanes();
    for (index, lane) in lanes.iter_mut().enumerate() {
        // A thread that never ran keeps nothing.
        if lane.jobs.is_none() {
            continue;
        }
        let id = source_id.clone();
        lane.send(
            index,
            Box::new(move |sessions| {
                match id {
                    Some(id) => sessions.kept.retain(|k| k.source_id.as_ref() != Some(&id)),
                    None => sessions.kept.clear(),
                }
                note(index, sessions, false);
            }),
        );
    }
}

/// `execute`, reusing the source a previous operation kept.
pub(super) fn execute<F>(
    sessions: &mut Sessions,
    apk: &[u8],
    command: Command,
    http: F,
) -> Result<Value, String>
where
    F: Fn(&HttpData) -> HttpResp + 'static,
{
    if command.op == "inspect" {
        return super::execute(apk, command, http);
    }
    check_command(&command)?;
    let _trim = cache_trim(&command)?;
    let (slot, key) = identity(apk, &command);
    let found = sessions
        .kept
        .iter()
        .position(|kept| kept.slot == slot && (!command.bulk_search || kept.key == key))
        .map(|index| sessions.kept.remove(index))
        .filter(|kept| kept.key == key && kept.used.elapsed() < IDLE)
        .and_then(|mut kept| kept.ext.ctx().vm().frames.is_empty().then_some(kept));
    let http = Rc::new(http);
    let reused = found.is_some();
    let retain = reused || !command.bulk_search;
    let mut kept = match found {
        Some(mut kept) => {
            begin(&mut kept, &command)?;
            connect(&mut kept.ext, host(&http));
            kept
        }
        _ => load(apk, &command, (slot, key), host(&http))?,
    };
    let mut result = perform(&mut kept.ext, &kept.opened, command.clone());
    if reused && stopped_by_runtime(&result) {
        sessions.retried += 1;
        disconnect(&mut kept.ext);
        kept = load(apk, &command, (slot, key), host(&http))?;
        result = perform(&mut kept.ext, &kept.opened, command);
    }
    disconnect(&mut kept.ext);
    if retain && keeps(&result) {
        kept.used = Instant::now();
        sessions.kept.insert(0, kept);
        sessions.kept.truncate(sessions.room);
    }
    result
}

fn host<F>(http: &Rc<F>) -> impl Fn(&HttpData) -> HttpResp + 'static
where
    F: Fn(&HttpData) -> HttpResp + 'static,
{
    let http = Rc::clone(http);
    move |request: &HttpData| http(request)
}

/// The host callback is valid only during the call that passed it.
fn disconnect(ext: &mut Keiyoushi) {
    connect(ext, |_: &HttpData| HttpResp {
        code: 599,
        message: "Source request failed".into(),
        headers: vec![],
        body: None,
    });
}

fn load<F>(apk: &[u8], command: &Command, (slot, key): (u64, u64), http: F) -> Result<Kept, String>
where
    F: Fn(&HttpData) -> HttpResp + 'static,
{
    let mut ext = prepare(apk, command)?;
    connect(&mut ext, http);
    let opened = open(&mut ext, command)?;
    Ok(Kept {
        ext,
        opened,
        slot,
        key,
        used: Instant::now(),
        source_id: command.settings_source_id.clone(),
    })
}

/// Readies a kept source for its next operation: what earlier operations
/// left unreachable is collected, and the limits start over.
fn begin(kept: &mut Kept, command: &Command) -> Result<(), String> {
    let roots: Vec<u32> = kept
        .opened
        .sources
        .iter()
        .map(Source::inst)
        .chain(kept.ext.ctx().last_instance())
        .collect();
    let vm = kept.ext.ctx().vm();
    vm.gc(&roots);
    vm.budget = BUDGET;
    vm.recursion_depth = 0;
    vm.fatal_site = None;
    locale_compat::set_default(&command.locale_id);
    browser_compat::begin_call(vm).map_err(|_| "Could not reuse the source".to_string())
}

/// A missing API or a runtime gap the interpreter itself hit (a method or
/// field it could not resolve, an internal stop): worth one run on a fresh
/// source when it came from a reused one. Not an exception the extension
/// threw, even one filed as AniNext's (Akuma throws
/// UnsupportedOperationException for its missing Latest list), and not an
/// execution limit: a fresh run would spend the whole limit again.
fn stopped_by_runtime(result: &Result<Value, String>) -> bool {
    let Err(error) = result else { return false };
    if error.starts_with("uncaught ") {
        return false;
    }
    let kind =
        diagnostics::diagnostic(error).and_then(|value| value["kind"].as_str().map(str::to_owned));
    matches!(kind.as_deref(), Some("unsupportedAPI" | "runtimeGap"))
}

/// Whether the source is still sound after this result.
fn keeps(result: &Result<Value, String>) -> bool {
    let Err(error) = result else { return true };
    let kind =
        diagnostics::diagnostic(error).and_then(|value| value["kind"].as_str().map(str::to_owned));
    !matches!(
        kind.as_deref(),
        Some("unsupportedAPI" | "executionLimit" | "runtimeGap")
    )
}

fn identity(apk: &[u8], command: &Command) -> (u64, u64) {
    let mut hasher = DefaultHasher::new();
    apk.hash(&mut hasher);
    command.source.hash(&mut hasher);
    command.settings_source_id.hash(&mut hasher);
    let slot = hasher.finish();
    let settings: BTreeMap<_, _> = command.settings.iter().collect();
    serde_json::to_string(&settings)
        .unwrap_or_default()
        .hash(&mut hasher);
    command.locale_id.hash(&mut hasher);
    command.time_zone_id.hash(&mut hasher);
    command.http_user_agent.hash(&mut hasher);
    command.cache_directory.hash(&mut hasher);
    (slot, hasher.finish())
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn command(op: Value) -> Command {
        let mut op = op;
        op["modern"] = json!(true);
        op["timeZoneID"] = json!("UTC");
        serde_json::from_value(op).unwrap()
    }
    fn page(_: &HttpData) -> HttpResp {
        HttpResp::ok("<html><body><div class=\"item\"><a href=\"/a\">A</a></div></body></html>")
    }
    fn outcome(result: Result<Value, String>) -> String {
        match result {
            Ok(value) => value.to_string(),
            Err(error) => format!("error: {error}"),
        }
    }

    /// A source that ran out of room, or hit an API AniNext lacks, may be
    /// stopped half way through its own code: it starts again from scratch.
    /// Errors the extension raised itself leave it in a state it handles.
    #[test]
    fn sources_stopped_by_the_runtime_are_not_kept() {
        assert!(keeps(&Ok(json!({}))));
        assert!(keeps(&Err("uncaught java.io.IOException: HTTP 500".into())));
        for error in [
            "instruction budget exceeded",
            "stack overflow",
            "resolution error: class not found: Lcom/example/Owned;",
        ] {
            assert!(!keeps(&Err(error.into())), "{error}");
        }
    }

    /// Temple Scan's website kept its source waiting for two minutes, and every
    /// other source someone opened waited with it.
    #[test]
    fn a_source_that_waits_holds_up_no_other_source() {
        let (go, wait) = mpsc::channel::<()>();
        let stuck = std::thread::spawn(move || {
            on_worker(Some("owned-stuck".into()), move |_| {
                let _ = wait.recv_timeout(Duration::from_secs(30));
            })
        });
        while !lanes().iter().any(|lane| lane.has("owned-stuck")) {
            std::thread::sleep(Duration::from_millis(5));
        }
        let began = Instant::now();
        for id in ["owned-one", "owned-two", "owned-three"] {
            assert_eq!(on_worker(Some(id.into()), |_| 7), Some(7), "{id}");
        }
        assert!(began.elapsed() < Duration::from_secs(10));
        assert!(!stuck.is_finished());
        go.send(()).unwrap();
        stuck.join().unwrap();
        assert!(on_worker::<()>(Some("owned-broken".into()), |_| panic!("owned")).is_none());
        assert_eq!(on_worker(Some("owned-broken".into()), |_| 7), Some(7));
        assert!(!lanes().iter().any(|lane| lane.has("owned-stuck")));
    }

    #[test]
    fn a_source_returns_to_the_thread_that_keeps_it() {
        let lane = |kept: Option<&str>, waiting, age: Option<u64>| Lane {
            kept: kept.map(str::to_owned),
            waiting,
            used: age.and_then(|age| Instant::now().checked_sub(Duration::from_secs(age))),
            ..Lane::EMPTY
        };
        let lanes = [
            lane(Some("a"), 1, Some(5)),
            lane(Some("b"), 0, Some(60)),
            lane(Some("c"), 0, Some(20)),
        ];
        assert_eq!(lane_for(&lanes, Some("a")), 0);
        assert_eq!(lane_for(&lanes, Some("c")), 2);
        // Another one takes the place of the source unused longest.
        assert_eq!(lane_for(&lanes, Some("d")), 1);
        assert_eq!(lane_for(&lanes, None), 1);
        let unused = [lane(Some("a"), 0, Some(5)), lane(None, 0, None)];
        assert_eq!(lane_for(&unused, Some("d")), 1);
    }

    /// MangaCloud runs its Turnstile check, then remembers in memory when it
    /// last shook hands with the site. A fresh source per screen forgot that,
    /// so the check reopened on Popular, Latest, a series and a chapter. A
    /// kept source checks once and goes straight to the catalog afterwards.
    #[test]
    fn mangacloud_checks_the_site_once_per_kept_session() {
        use std::cell::RefCell;
        use std::collections::VecDeque;
        use std::rc::Rc;
        let dir = std::env::var("MANGA_TEST_APK_DIR").expect("Run test-manga-runtime.sh");
        let apk = std::fs::read(format!("{dir}/tachiyomi-en.mangacloud-v1.6.2.apk")).unwrap();
        let catalog = r#"{"data":{"list":[{"id":"abc","title":"Owned story","cover":{"id":"c1","f":"webp"}}]}}"#;
        let host = |log: Rc<RefCell<Vec<String>>>| {
            let events = RefCell::new(VecDeque::<Value>::new());
            move |request: &HttpData| {
                if request.method == "AC_BROWSER" {
                    let body: Value =
                        serde_json::from_str(request.body.as_deref().unwrap()).unwrap();
                    let response = match body["op"].as_str().unwrap() {
                        "load" => {
                            log.borrow_mut().push("check".into());
                            let url = &body["url"];
                            events.borrow_mut().extend([
                                json!({"type":"started","url":url}),
                                json!({"type":"finished","url":url}),
                                json!({"type":"message","name":"turnstileBridge","method":"postMessage","message":"token:owned"}),
                            ]);
                            json!({})
                        }
                        "next" => events
                            .borrow_mut()
                            .pop_front()
                            .unwrap_or_else(|| json!({"type":"idle"})),
                        _ => json!({}),
                    };
                    return HttpResp::ok(response.to_string());
                }
                log.borrow_mut()
                    .push(format!("{} {}", request.method, request.url));
                if request.url.ends_with("/auth/handshake") {
                    return HttpResp::ok("{}");
                }
                if request.url.ends_with("/comic/library") {
                    // Match the generated serializer with kotlinx JSON defaults.
                    // The API can reject explicit null optional filters.
                    let body: Value =
                        serde_json::from_slice(request.body_bytes.as_deref().unwrap()).unwrap();
                    assert_eq!(body, json!({"title":"Blue & White","page":1}));
                    return HttpResp::ok(
                        r#"{"data":[{"id":"abc","title":"Owned story","cover":{"id":"c1","f":"webp"}}]}"#,
                    );
                }
                HttpResp::ok(catalog)
            }
        };
        let handshakes = |log: &[String]| {
            log.iter()
                .filter(|line| line.as_str() == "POST https://api.mangacloud.org/auth/handshake")
                .count()
        };
        let first = |result: Value| result["mangas"][0]["title"].as_str().map(str::to_owned);

        let log = Rc::new(RefCell::new(Vec::new()));
        let mut sessions = Sessions::default();
        for op in ["popular", "latest", "search", "popular"] {
            let result = execute(
                &mut sessions,
                &apk,
                command(
                    json!({"op":op,"page":1,"query":"Blue & White","bulkSearch":op == "search"}),
                ),
                host(log.clone()),
            )
            .unwrap();
            assert_eq!(first(result).as_deref(), Some("Owned story"), "{op}");
        }
        let kept = log.borrow().clone();
        assert_eq!(
            kept.iter().filter(|line| *line == "check").count(),
            1,
            "{kept:?}"
        );
        assert_eq!(handshakes(&kept), 1, "{kept:?}");
        assert_eq!(kept.len(), 1 + 1 + 4, "{kept:?}");

        // A cold bulk call must not install another VM or evict the reader's.
        let original_key = sessions.kept[0].key;
        let mut cold = command(json!({"op":"search","query":"Blue & White","bulkSearch":true}));
        cold.locale_id = "de-DE".into();
        execute(
            &mut sessions,
            &apk,
            cold,
            host(Rc::new(RefCell::new(Vec::new()))),
        )
        .unwrap();
        assert_eq!(sessions.kept.len(), 1);
        assert_eq!(sessions.kept[0].key, original_key);

        // The same screens without a kept source check the site every time.
        let log = Rc::new(RefCell::new(Vec::new()));
        for op in ["popular", "latest"] {
            let result =
                super::super::execute(&apk, command(json!({"op":op,"page":1})), host(log.clone()))
                    .unwrap();
            assert_eq!(first(result).as_deref(), Some("Owned story"), "{op}");
        }
        assert_eq!(handshakes(&log.borrow()), 2, "{:?}", log.borrow());
    }

    /// A reused source that stops on AniNext's side runs the same screen once
    /// more on a fresh load, so a fault in reuse needs no manual retry.
    #[test]
    fn a_reused_source_stopped_by_the_runtime_is_retried_on_a_fresh_load() {
        use std::cell::Cell;
        let dir = std::env::var("MANGA_TEST_APK_DIR").expect("Run test-manga-runtime.sh");
        let apk = std::fs::read(format!("{dir}/tachiyomi-en.mangakatana-v1.6.2.apk")).unwrap();
        let requests = Rc::new(Cell::new(0));
        let counted = |requests: Rc<Cell<usize>>| {
            move |request: &HttpData| {
                requests.set(requests.get() + 1);
                page(request)
            }
        };
        let op = json!({"op":"popular","page":1});
        let mut sessions = Sessions::default();
        let first = execute(
            &mut sessions,
            &apk,
            command(op.clone()),
            counted(requests.clone()),
        );
        assert!(first.is_ok(), "{first:?}");
        assert_eq!(sessions.kept.len(), 1);
        // Break the kept source: parsing a page is no longer available.
        let vm = sessions.kept[0].ext.ctx().vm();
        let parse: Vec<_> = vm
            .natives
            .keys()
            .filter(|(class, _, _)| vm.str_of(*class) == "Lorg/jsoup/Jsoup;")
            .copied()
            .collect();
        assert!(!parse.is_empty());
        for key in parse {
            vm.natives.remove(&key);
        }
        let again = execute(&mut sessions, &apk, command(op), counted(requests.clone()));
        assert_eq!(outcome(again), outcome(first));
        assert_eq!(
            requests.get(),
            3,
            "the broken try and the fresh one both asked"
        );
        assert_eq!(sessions.retried, 1);
        assert_eq!(sessions.kept.len(), 1);
    }

    /// Every pinned extension answers the same from a kept source as from a
    /// fresh one, screen after screen: collecting between operations and the
    /// per-call resets lose nothing an operation needs.
    #[test]
    #[ignore]
    fn kept_sources_answer_like_fresh_ones() {
        let dir = std::env::var("MANGA_TEST_APK_DIR").expect("Run test-manga-runtime.sh");
        let mut paths: Vec<_> = std::fs::read_dir(&dir)
            .unwrap()
            .filter_map(|entry| entry.ok().map(|entry| entry.path()))
            .filter(|path| path.extension().is_some_and(|x| x == "apk"))
            .collect();
        paths.sort();
        // Several screens in a row: each one collects twice (before reuse
        // and before the call), which is what exposed slots listed twice.
        // No later pages: a kept source remembers where page 1 ended (Pixiv)
        // and a fresh one does not, as on Android.
        let ops = [
            json!({"op":"popular","page":1}),
            json!({"op":"latest","page":1}),
            json!({"op":"search","query":"a","page":1}),
            json!({"op":"search","query":"a","page":1}),
            json!({"op":"latest","page":1}),
            json!({"op":"popular","page":1}),
        ];
        let mut different = Vec::new();
        for path in paths {
            let apk = std::fs::read(&path).unwrap();
            let mut sessions = Sessions::default();
            for (step, op) in ops.iter().enumerate() {
                let fresh = outcome(super::super::execute(&apk, command(op.clone()), page));
                let kept = outcome(execute(&mut sessions, &apk, command(op.clone()), page));
                // A retry on a fresh load would hide a fault in reuse.
                if kept != fresh || sessions.retried > 0 {
                    different.push(format!(
                        "{} step {step}:\n  fresh {}\n  kept  {}",
                        path.display(),
                        fresh.chars().take(200).collect::<String>(),
                        kept.chars().take(200).collect::<String>()
                    ));
                    break;
                }
            }
        }
        assert!(different.is_empty(), "{}", different.join("\n"));
    }
}
