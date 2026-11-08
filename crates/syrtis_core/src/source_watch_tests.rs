use super::*;
use crate::{RemoteSourceContextV1, RemoteSourceScopeTokenV1};
use std::fs;
use tempfile::TempDir;

fn context(home: &Path, settings: scanner::ScannerSettings) -> ResolvedLocalSourceContext {
    context_with_cache(home, settings, &home.join("owned-cache"))
}

fn context_with_cache(
    home: &Path,
    settings: scanner::ScannerSettings,
    cache: &Path,
) -> ResolvedLocalSourceContext {
    let config = home.join("platform-config");
    let data = home.join("platform-data");
    let fingerprint =
        RemoteSourceContextV1::preview_fingerprint(home, &config, &data, cache, &settings).unwrap();
    RemoteSourceContextV1::new(
        home,
        config,
        data,
        cache,
        settings,
        RemoteSourceScopeTokenV1::new(fingerprint, 1),
    )
    .unwrap()
    .local()
    .clone()
}

fn options(client: &str) -> LocalParseOptions {
    LocalParseOptions {
        clients: Some(vec![client.to_owned()]),
        ..Default::default()
    }
}

fn write(path: &Path, contents: &[u8]) {
    fs::create_dir_all(path.parent().unwrap()).unwrap();
    fs::write(path, contents).unwrap();
}

fn owns(manifest: &LocalSourceWatchManifest, path: &Path) -> bool {
    manifest.watch_roots().iter().any(|root| {
        root.source_root == path || (root.is_directory && path.starts_with(&root.source_root))
    })
}

#[test]
fn missing_root_recovery_and_known_topology_boundary() {
    let home = TempDir::new().unwrap();
    let context = context(home.path(), Default::default());
    let root = context.resolve_client_path(ClientId::Jcode).unwrap();
    let missing = capture_local_source_watch_manifest(&context, &options("jcode")).unwrap();
    assert!(owns(&missing, &root));
    assert!(!missing.check_known_sources().unwrap());
    fs::create_dir_all(&root).unwrap();
    assert!(missing.check_known_sources().unwrap());
    let empty = capture_local_source_watch_manifest(&context, &options("jcode")).unwrap();
    let session = root.join("session_a.json");
    write(&session, b"{\"messages\":[]}");
    // Known verification must not enumerate a new child. Directory hints and
    // periodic authoritative discovery are intentionally a separate boundary.
    assert!(!empty.check_known_sources().unwrap());
    let discovered = capture_local_source_watch_manifest(&context, &options("jcode")).unwrap();
    assert!(!discovered.check_known_sources().unwrap());
    fs::remove_file(&session).unwrap();
    assert!(discovered.check_known_sources().unwrap());
}

#[test]
fn missing_journal_creation_and_same_metadata_rewrite_invalidate() {
    let home = TempDir::new().unwrap();
    let context = context(home.path(), Default::default());
    let session = context
        .resolve_client_path(ClientId::Jcode)
        .unwrap()
        .join("session_a.json");
    write(&session, b"{\"messages\":[]}");
    let journal = crate::sessions::jcode::jcode_journal_path(&session);
    let missing = capture_local_source_watch_manifest(&context, &options("jcode")).unwrap();
    write(&journal, b"aaaa\n");
    assert!(missing.check_known_sources().unwrap());
    let before = capture_local_source_watch_manifest(&context, &options("jcode")).unwrap();
    let modified = fs::metadata(&journal).unwrap().modified().unwrap();
    fs::write(&journal, b"bbbb\n").unwrap();
    fs::File::options()
        .write(true)
        .open(&journal)
        .unwrap()
        .set_times(fs::FileTimes::new().set_modified(modified))
        .unwrap();
    assert!(before.check_known_sources().unwrap());
    let after = capture_local_source_watch_manifest(&context, &options("jcode")).unwrap();
    assert!(!after.check_known_sources().unwrap());
    assert!(
        before.check_known_sources().unwrap(),
        "a second capture must not overwrite the first baseline"
    );
}

#[test]
fn sampled_regions_detect_same_metadata_writes_without_changing_the_baseline() {
    let home = TempDir::new().unwrap();
    let context = context(home.path(), Default::default());
    let path = context.resolve_client_path(ClientId::Omp).unwrap().join("project/large.jsonl");
    let original = vec![b' '; 65_536];
    write(&path, &original);
    let modified = fs::metadata(&path).unwrap().modified().unwrap();
    let baseline = capture_local_source_watch_manifest(&context, &options("omp")).unwrap();
    for offset in [1024, 16_384, 32_768, 49_152, 64_512] {
        let mut changed = original.clone();
        changed[offset] = b'x';
        fs::write(&path, &changed).unwrap();
        fs::File::options().write(true).open(&path).unwrap()
            .set_times(fs::FileTimes::new().set_modified(modified)).unwrap();
        let (paths, replacement) = changed_paths(baseline.verify_changes().unwrap());
        assert_eq!(paths, vec![path.clone()]);
        assert!(matches!(replacement.verify_changes().unwrap(), LocalSourceVerification::Unchanged));
        assert!(baseline.check_known_sources().unwrap());
        fs::write(&path, &original).unwrap();
        fs::File::options().write(true).open(&path).unwrap()
            .set_times(fs::FileTimes::new().set_modified(modified)).unwrap();
        assert!(matches!(baseline.verify_changes().unwrap(), LocalSourceVerification::Unchanged));
        assert!(replacement.check_known_sources().unwrap());
    }
}

#[test]
fn dynamic_variant_relocation_and_absent_target_remain_owned() {
    let home = TempDir::new().unwrap();
    let context = context(home.path(), Default::default());
    let variant = home.path().join(".cc-mirror/variant/variant.json");
    let config = home.path().join("relocated-a");
    write(
        &variant,
        serde_json::json!({"configDir": config})
            .to_string()
            .as_bytes(),
    );
    let first = capture_local_source_watch_manifest(&context, &options("claude")).unwrap();
    assert!(owns(&first, &config.join("projects")));
    assert!(!first.check_known_sources().unwrap());
    let next = home.path().join("relocated-b");
    fs::write(&variant, serde_json::json!({"configDir": next}).to_string()).unwrap();
    assert!(first.check_known_sources().unwrap());
    let second = capture_local_source_watch_manifest(&context, &options("claude")).unwrap();
    assert!(owns(&second, &next.join("projects")));
    assert!(!second.check_known_sources().unwrap());
    fs::create_dir_all(next.join("projects")).unwrap();
    assert!(second.check_known_sources().unwrap());
}

#[test]
fn database_wal_changes_and_readable_empty_wal_equivalence() {
    let home = TempDir::new().unwrap();
    let context = context(home.path(), Default::default());
    let database = context.resolve_client_path(ClientId::Zcode).unwrap();
    fs::create_dir_all(database.parent().unwrap()).unwrap();
    let producer = Connection::open(&database).unwrap();
    producer.execute_batch("PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0; CREATE TABLE usage(value INTEGER); INSERT INTO usage VALUES(1);").unwrap();
    let baseline = capture_local_source_watch_manifest(&context, &options("zcode")).unwrap();
    assert!(owns(&baseline, &database));
    assert!(owns(&baseline, &suffix(&database, "-wal")));
    assert!(!baseline.check_known_sources().unwrap());
    producer.execute("INSERT INTO usage VALUES(2)", []).unwrap();
    assert!(baseline.check_known_sources().unwrap());
    drop(producer);
    let absent = capture_local_source_watch_manifest(&context, &options("zcode")).unwrap();
    let wal = suffix(&database, "-wal");
    fs::write(&wal, b"").unwrap();
    assert!(!absent.check_known_sources().unwrap());
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(&wal, fs::Permissions::from_mode(0o0)).unwrap();
        assert!(absent.check_known_sources().is_err());
        fs::set_permissions(&wal, fs::Permissions::from_mode(0o600)).unwrap();
    }
    fs::remove_file(wal).unwrap();
    assert!(!absent.check_known_sources().unwrap());
}

#[test]
fn full_scan_targets_changed_database_pairs_and_keeps_both_observations() {
    let home = TempDir::new().unwrap();
    let context = context(home.path(), Default::default());
    let database = context.resolve_client_path(ClientId::Zcode).unwrap();
    let wal = suffix(&database, "-wal");
    fs::create_dir_all(database.parent().unwrap()).unwrap();
    let producer = Connection::open(&database).unwrap();
    producer.execute_batch("PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0; CREATE TABLE usage(value INTEGER); INSERT INTO usage VALUES(1);").unwrap();
    for mode in ["db", "wal", "both"] {
        let baseline = capture_local_source_watch_manifest(&context, &options("zcode")).unwrap();
        assert!(matches!(baseline.verify_changes().unwrap(), LocalSourceVerification::Unchanged));
        let db_before = observe(&database, ProbeKind::Database).unwrap();
        let wal_before = observe(&wal, ProbeKind::Wal).unwrap();
        if mode != "db" {
            producer.execute("INSERT INTO usage VALUES(2)", []).unwrap();
        }
        if mode != "wal" {
            producer.execute_batch("PRAGMA wal_checkpoint(PASSIVE);").unwrap();
        }
        assert_eq!(observe(&database, ProbeKind::Database).unwrap() != db_before, mode != "wal");
        assert_eq!(observe(&wal, ProbeKind::Wal).unwrap() != wal_before, mode != "db");
        let (paths, replacement) = changed_paths(baseline.verify_changes().unwrap());
        assert_eq!(paths, vec![database.clone()]);
        assert!(matches!(replacement.verify_changes().unwrap(), LocalSourceVerification::Unchanged));
        producer.execute("INSERT INTO usage VALUES(3)", []).unwrap();
        assert!(replacement.check_known_sources().unwrap(), "late WAL change");
        let (_, next) = changed_paths(replacement.verify_changes().unwrap());
        producer.execute_batch("PRAGMA wal_checkpoint(PASSIVE);").unwrap();
        assert!(next.check_known_sources().unwrap(), "late database change");
    }
    let other = home.path().join("other-input");
    write(&other, b"data");
    let baseline = capture_local_source_watch_manifest(&context, &options("zcode")).unwrap();
    baseline.known.lock().unwrap().insert(&other, ProbeKind::File, true).unwrap();
    fs::remove_file(&other).unwrap();
    producer.execute("INSERT INTO usage VALUES(4)", []).unwrap();
    assert!(matches!(baseline.verify_changes().unwrap(), LocalSourceVerification::Rediscover));
}

#[test]
fn hinted_database_pairs_preserve_pre_ingestion_observations() {
    let home = TempDir::new().unwrap();
    let context = context(home.path(), Default::default());
    let database = context.resolve_client_path(ClientId::Zcode).unwrap();
    let wal = suffix(&database, "-wal");
    fs::create_dir_all(database.parent().unwrap()).unwrap();
    let producer = Connection::open(&database).unwrap();
    producer.execute_batch("PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0; CREATE TABLE usage(value INTEGER); INSERT INTO usage VALUES(1);").unwrap();
    let hint = |paths: &[&Path]| paths.iter().map(|path| {
        reqwest::Url::from_file_path(path).unwrap().to_string()
    }).collect::<Vec<_>>();
    for hinted in [vec![database.as_path()], vec![wal.as_path()], vec![database.as_path(), wal.as_path()]] {
        let baseline = capture_local_source_watch_manifest(&context, &options("zcode")).unwrap();
        assert!(matches!(
            baseline.verify_hinted_changes(context.home_dir(), &hint(&hinted)).unwrap(),
            LocalSourceVerification::Rediscover
        ));
        producer.execute("INSERT INTO usage VALUES(2)", []).unwrap();
        let (paths, replacement) = changed_paths(
            baseline.verify_hinted_changes(context.home_dir(), &hint(&hinted)).unwrap(),
        );
        assert_eq!(paths, vec![database.clone()]);
        assert!(!replacement.check_known_sources().unwrap());
        producer.execute("INSERT INTO usage VALUES(3)", []).unwrap();
        assert!(replacement.check_known_sources().unwrap());
    }
    // A main-file update also qualifies, even when the WAL itself is unchanged.
    let baseline = capture_local_source_watch_manifest(&context, &options("zcode")).unwrap();
    producer.execute_batch("PRAGMA wal_checkpoint(PASSIVE);").unwrap();
    let (paths, replacement) = changed_paths(
        baseline.verify_hinted_changes(context.home_dir(), &hint(&[database.as_path()])).unwrap(),
    );
    assert_eq!(paths, vec![database.clone()]);
    assert!(!replacement.check_known_sources().unwrap());
    producer.execute("INSERT INTO usage VALUES(4)", []).unwrap();
    producer.execute_batch("PRAGMA wal_checkpoint(PASSIVE);").unwrap();
    assert!(replacement.check_known_sources().unwrap());
}

#[test]
fn hinted_database_pair_rediscovers_wal_topology_changes() {
    let home = TempDir::new().unwrap();
    let context = context(home.path(), Default::default());
    let database = context.resolve_client_path(ClientId::Zcode).unwrap();
    let wal = suffix(&database, "-wal");
    fs::create_dir_all(database.parent().unwrap()).unwrap();
    let producer = Connection::open(&database).unwrap();
    producer.execute_batch("PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0; CREATE TABLE usage(value INTEGER); INSERT INTO usage VALUES(1);").unwrap();
    let hint = vec![reqwest::Url::from_file_path(&database).unwrap().to_string()];
    let baseline = capture_local_source_watch_manifest(&context, &options("zcode")).unwrap();
    let saved = suffix(&wal, ".saved");
    fs::rename(&wal, &saved).unwrap();
    fs::copy(&saved, &wal).unwrap();
    assert!(matches!(
        baseline.verify_hinted_changes(context.home_dir(), &hint).unwrap(),
        LocalSourceVerification::Rediscover
    ));
    assert!(matches!(baseline.verify_changes().unwrap(), LocalSourceVerification::Rediscover));
    fs::remove_file(&wal).unwrap();
    assert!(matches!(
        baseline.verify_hinted_changes(context.home_dir(), &hint).unwrap(),
        LocalSourceVerification::Rediscover
    ));
    assert!(matches!(baseline.verify_changes().unwrap(), LocalSourceVerification::Rediscover));
    fs::rename(&saved, &wal).unwrap();
    drop(producer);
    let absent = capture_local_source_watch_manifest(&context, &options("zcode")).unwrap();
    fs::write(&wal, b"").unwrap();
    assert!(matches!(
        absent.verify_hinted_changes(context.home_dir(), &hint).unwrap(),
        LocalSourceVerification::Rediscover
    ));
    assert!(matches!(absent.verify_changes().unwrap(), LocalSourceVerification::Unchanged));
    let empty_wal = capture_local_source_watch_manifest(&context, &options("zcode")).unwrap();
    fs::remove_file(&wal).unwrap();
    assert!(matches!(
        empty_wal.verify_hinted_changes(context.home_dir(), &hint).unwrap(),
        LocalSourceVerification::Rediscover
    ));
    assert!(matches!(empty_wal.verify_changes().unwrap(), LocalSourceVerification::Unchanged));
    let producer = Connection::open(&database).unwrap();
    producer.execute_batch("PRAGMA wal_autocheckpoint=0; INSERT INTO usage VALUES(2);").unwrap();
    assert!(matches!(
        absent.verify_hinted_changes(context.home_dir(), &hint).unwrap(),
        LocalSourceVerification::Rediscover
    ));
    assert!(matches!(absent.verify_changes().unwrap(), LocalSourceVerification::Rediscover));
}

#[test]
fn sqlite_lookalike_known_file_remains_a_file_hint() {
    let home = TempDir::new().unwrap();
    let context = context(home.path(), Default::default());
    let path = home.path().join("ordinary.db-wal");
    write(&path, b"before");
    let baseline = capture_local_source_watch_manifest(&context, &options("jcode")).unwrap();
    baseline.known.lock().unwrap().insert(&path, ProbeKind::File, true).unwrap();
    fs::write(&path, b"after").unwrap();
    let hint = vec![reqwest::Url::from_file_path(&path).unwrap().to_string()];
    let (paths, replacement) = changed_paths(
        baseline.verify_hinted_changes(context.home_dir(), &hint).unwrap(),
    );
    assert_eq!(paths, vec![path]);
    assert!(!replacement.check_known_sources().unwrap());
}

#[test]
fn opencode_directories_do_not_block_database_watch_capture() {
    let home = TempDir::new().unwrap();
    let context = context(home.path(), Default::default());
    let root = context
        .resolve_client_root(crate::PathRoot::XdgData)
        .unwrap()
        .join("opencode");
    for name in ["log", "storage", "opencode-skipped.db"] {
        fs::create_dir_all(root.join(name)).unwrap();
    }
    #[cfg(unix)]
    std::os::unix::fs::symlink(root.join("log"), root.join("log-link")).unwrap();
    let database = root.join("opencode.db");
    let producer = Connection::open(&database).unwrap();
    producer.execute_batch("PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0; CREATE TABLE usage(value INTEGER); INSERT INTO usage VALUES(1);").unwrap();
    let scan =
        scanner::scan_all_clients_with_source_context(&context, &["opencode".to_owned()]).unwrap();
    assert_eq!(scan.opencode_dbs, vec![database.clone()]);
    let baseline = capture_local_source_watch_manifest(&context, &options("opencode")).unwrap();
    assert!(owns(&baseline, &database));
    assert!(owns(&baseline, &suffix(&database, "-wal")));
    assert!(!baseline.check_known_sources().unwrap());
    producer.execute("INSERT INTO usage VALUES(2)", []).unwrap();
    assert!(baseline.check_known_sources().unwrap());
    let current = capture_local_source_watch_manifest(&context, &options("opencode")).unwrap();
    assert!(!current.check_known_sources().unwrap());
}

#[cfg(unix)]
#[test]
fn sqlite_watch_sampling_accepts_symlinked_database_and_wal() {
    use std::os::unix::fs::symlink;
    let home = TempDir::new().unwrap();
    let home_path = fs::canonicalize(home.path()).unwrap();
    let context = context(&home_path, Default::default());
    let database = home_path.join("actual.sqlite");
    let producer = Connection::open(&database).unwrap();
    producer.execute_batch("PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0; CREATE TABLE usage(value INTEGER); INSERT INTO usage VALUES(1);").unwrap();
    let root = context
        .resolve_client_root(crate::PathRoot::XdgData)
        .unwrap()
        .join("opencode");
    fs::create_dir_all(&root).unwrap();
    let alias = root.join("opencode.db");
    symlink(&database, &alias).unwrap();
    symlink(suffix(&database, "-wal"), suffix(&alias, "-wal")).unwrap();
    let baseline = capture_local_source_watch_manifest(&context, &options("opencode")).unwrap();
    assert!(owns(&baseline, &database));
    for sidecar in [suffix(&database, "-shm"), suffix(&alias, "-shm")] {
        assert!(baseline.policy_scopes().iter().any(|scope| {
            scope.path == sidecar && !scope.is_directory
                && scope.policy == LocalSourceWatchPolicy::SqliteSharedMemory
        }));
    }
    for input in [&database, &alias, &suffix(&database, "-wal"), &suffix(&alias, "-wal")] {
        assert!(baseline.policy_scopes().iter().any(|scope| {
            scope.path == *input && !scope.is_directory
                && scope.policy == LocalSourceWatchPolicy::SqliteInput
        }));
    }
    assert!(!baseline.check_known_sources().unwrap());
    producer.execute("INSERT INTO usage VALUES(2)", []).unwrap();
    assert!(baseline.check_known_sources().unwrap());
    let current = capture_local_source_watch_manifest(&context, &options("opencode")).unwrap();
    assert!(!current.check_known_sources().unwrap());
}

#[cfg(unix)]
#[test]
fn unreadable_is_not_absent_even_for_empty_dependencies() {
    use std::os::unix::fs::PermissionsExt;
    let home = TempDir::new().unwrap();
    let context = context(home.path(), Default::default());
    let session = context
        .resolve_client_path(ClientId::Jcode)
        .unwrap()
        .join("session_a.json");
    write(&session, b"{}");
    let baseline = capture_local_source_watch_manifest(&context, &options("jcode")).unwrap();
    let journal = crate::sessions::jcode::jcode_journal_path(&session);
    write(&journal, b"");
    fs::set_permissions(&journal, fs::Permissions::from_mode(0o0)).unwrap();
    assert!(baseline.check_known_sources().is_err());
    assert!(capture_local_source_watch_manifest(&context, &options("jcode")).is_err());
    fs::set_permissions(&journal, fs::Permissions::from_mode(0o600)).unwrap();
    assert!(baseline.check_known_sources().unwrap());
}

#[cfg(unix)]
#[test]
fn symlink_recovery_aliases_are_preserved() {
    use std::os::unix::fs::symlink;
    let home = TempDir::new().unwrap();
    let raw = fs::canonicalize(home.path()).unwrap().join("sessions");
    let declared = home.path().join("declared");
    fs::create_dir_all(&raw).unwrap();
    symlink(&raw, &declared).unwrap();
    let mut settings = scanner::ScannerSettings::default();
    // The environment-independent fixture is confined; approve both aliases.
    settings
        .extra_scan_paths
        .insert("jcode".into(), vec![declared.clone(), raw.clone()]);
    let context = context(home.path(), settings);
    let session = raw.join("session_a.json");
    write(&session, b"{}");
    let baseline = capture_local_source_watch_manifest(&context, &options("jcode")).unwrap();
    assert!(owns(&baseline, &declared));
    assert!(owns(&baseline, &raw));
    assert!(!baseline.check_known_sources().unwrap());
    fs::write(&session, b"{ }").unwrap();
    assert!(baseline.check_known_sources().unwrap());
}

#[cfg(unix)]
#[test]
fn native_non_utf8_missing_root_preserves_identity_and_recovers_where_supported() {
    use std::os::unix::ffi::OsStringExt;
    let home = TempDir::new().unwrap();
    let raw = fs::canonicalize(home.path())
        .unwrap()
        .join(std::ffi::OsString::from_vec(b"sessions-\xff".to_vec()));
    let mut settings = scanner::ScannerSettings::default();
    settings
        .extra_scan_paths
        .insert("jcode".into(), vec![raw.clone()]);
    let context = context(home.path(), settings);
    let baseline = capture_local_source_watch_manifest(&context, &options("jcode")).unwrap();
    assert!(
        owns(&baseline, &raw),
        "missing native root must not be lossy-converted"
    );
    assert!(!baseline.check_known_sources().unwrap());
    // macOS APFS rejects creation with EILSEQ. Missing-root identity is still
    // required; physical non-UTF8 source recovery is exercised on Unix hosts
    // whose native filesystem accepts these names.
    match fs::create_dir_all(&raw) {
        Ok(()) => {
            write(&raw.join("session_a.json"), b"{}");
            assert!(baseline.check_known_sources().unwrap());
            let current = capture_local_source_watch_manifest(&context, &options("jcode")).unwrap();
            assert!(owns(&current, &raw));
            assert!(!current.check_known_sources().unwrap());
        }
        Err(error) => {
            assert_eq!(
                error.raw_os_error(),
                Some(libc::EILSEQ),
                "unexpected filesystem failure"
            );
        }
    }
}

#[test]
fn metadata_spills_while_roots_and_retained_heap_stay_bounded() {
    let home = TempDir::new().unwrap();
    let context = context(home.path(), Default::default());
    let root = context.resolve_client_path(ClientId::Jcode).unwrap();
    fs::create_dir_all(&root).unwrap();
    let small = capture_local_source_watch_manifest(&context, &options("jcode")).unwrap();
    for index in 0..1200 {
        write(&root.join(format!("session_{index:04}.json")), b"{}");
    }
    let large = capture_local_source_watch_manifest(&context, &options("jcode")).unwrap();
    assert_eq!(small.watch_roots().len(), large.watch_roots().len());
    assert!(large.retained_bytes() < 1024 * 1024);
    let store = match large.known.lock() {
        Ok(store) => store,
        Err(_) => panic!("manifest lock poisoned"),
    };
    let rows: i64 = store
        .db
        .query_row("SELECT COUNT(*) FROM temp.watch_known", [], |row| {
            row.get(0)
        })
        .unwrap();
    assert!(
        rows >= 2400,
        "each source and absent journal has immutable metadata"
    );
    let temp_store: i64 = store
        .db
        .pragma_query_value(None, "temp_store", |row| row.get(0))
        .unwrap();
    assert_eq!(temp_store, 1);
    drop(store);
    fs::write(root.join("session_1199.json"), b"{ }").unwrap();
    assert!(large.check_known_sources().unwrap());
}

#[test]
fn every_specialized_file_parser_keeps_its_effective_siblings() {
    for client in [
        ClientId::Claude,
        ClientId::Droid,
        ClientId::Kimi,
        ClientId::RooCode,
        ClientId::KiloCode,
        ClientId::Cline,
        ClientId::Grok,
        ClientId::Kiro,
    ] {
        let home = TempDir::new().unwrap();
        let context = context(home.path(), Default::default());
        let root = context.resolve_client_path(client).unwrap();
        let (source, dependency) = match client {
            ClientId::Claude => {
                let source = root.join("project/agent_child.jsonl");
                let dependency = source.with_file_name("agent_child.meta.json");
                (source, dependency)
            }
            ClientId::Droid => {
                let source = root.join("session.settings.json");
                let dependency = crate::sessions::droid::droid_jsonl_path(&source).unwrap();
                (source, dependency)
            }
            ClientId::Kimi => {
                let source = root.join("group/session/wire.jsonl");
                let dependency = crate::sessions::kimi::kimi_config_path(&source).unwrap();
                (source, dependency)
            }
            ClientId::RooCode | ClientId::KiloCode | ClientId::Cline => {
                let source = root.join("task/ui_messages.json");
                let dependency = crate::sessions::roocode::history_path_for_ui_messages(&source);
                (source, dependency)
            }
            ClientId::Grok => {
                let source = root.join("session/updates.jsonl");
                let dependency = source.with_file_name("signals.json");
                (source, dependency)
            }
            ClientId::Kiro => {
                let source = home
                    .path()
                    .join(".kiro/sessions/workspace/sess_02f1c107/session.json");
                let dependency =
                    crate::sessions::kiro::kiro_related_messages_path(&source).unwrap();
                (source, dependency)
            }
            _ => unreachable!(),
        };
        write(&source, b"{}\n");
        let baseline =
            capture_local_source_watch_manifest(&context, &options(client.as_str())).unwrap();
        assert!(
            owns(&baseline, &dependency),
            "missing dependency ownership for {}",
            client.as_str()
        );
        assert!(!baseline.check_known_sources().unwrap());
        write(&dependency, b"{ }\n");
        assert!(
            baseline.check_known_sources().unwrap(),
            "sibling-only change missed for {}",
            client.as_str()
        );
    }
}

#[test]
fn claude_sidechain_parent_and_copilot_missing_event_recover_without_primary_writes() {
    let home = TempDir::new().unwrap();
    let context = context(home.path(), Default::default());
    let projects = context.resolve_client_path(ClientId::Claude).unwrap();
    let child = projects.join("project/parent-session/subagents/agent-child.jsonl");
    write(
        &child,
        b"{\"type\":\"user\",\"isSidechain\":true,\"sessionId\":\"parent-session\"}\n",
    );
    let parent = crate::sessions::claudecode::parent_session_paths_for_cache(&child)
        .into_iter()
        .next()
        .unwrap();
    let baseline = capture_local_source_watch_manifest(&context, &options("claude")).unwrap();
    write(&parent, b"{}\n");
    assert!(baseline.check_known_sources().unwrap());

    let database = home.path().join(".copilot/data.db");
    fs::create_dir_all(database.parent().unwrap()).unwrap();
    let producer = Connection::open(database).unwrap();
    producer
        .execute_batch("CREATE TABLE usage(value INTEGER);")
        .unwrap();
    let event = home
        .path()
        .join(".copilot/session-state/known/events.jsonl");
    fs::create_dir_all(event.parent().unwrap()).unwrap();
    let baseline = capture_local_source_watch_manifest(&context, &options("copilot")).unwrap();
    assert!(owns(&baseline, &event));
    write(&event, b"{}\n");
    assert!(baseline.check_known_sources().unwrap());
}

#[test]
fn cache_named_source_inputs_are_not_blanket_ignored() {
    let home = TempDir::new().unwrap();
    let context = context(home.path(), Default::default());
    let session = context
        .resolve_client_path(ClientId::Jcode)
        .unwrap()
        .join("cache/session_a.json");
    write(&session, b"{}");
    let baseline = capture_local_source_watch_manifest(&context, &options("jcode")).unwrap();
    assert!(!baseline.ignored_paths().contains(&session));
    fs::write(&session, b"{ }").unwrap();
    assert!(baseline.check_known_sources().unwrap());
    // Canonical store writes are deliberately excluded from source dirt.
    let store = crate::usage_store::open_database(context.usage_dir()).unwrap();
    store.execute_batch("CREATE TABLE manifest_owned_output_probe(value INTEGER); INSERT INTO manifest_owned_output_probe VALUES(1);").unwrap();
    let fresh = capture_local_source_watch_manifest(&context, &options("jcode")).unwrap();
    store
        .execute("INSERT INTO manifest_owned_output_probe VALUES(2)", [])
        .unwrap();
    assert!(!fresh.check_known_sources().unwrap());
}

#[test]
fn retained_history_updates_dirty_claude_but_not_unrelated_source_scopes() {
    let home = TempDir::new().unwrap();
    let context = context(home.path(), Default::default());
    let source = context
        .resolve_client_path(ClientId::Claude)
        .unwrap()
        .join("project/session.jsonl");
    let row = |id: &str| {
        serde_json::json!({
        "type": "assistant", "timestamp": "2026-01-01T00:00:00Z", "requestId": id,
        "message": { "id": id, "model": "claude-sonnet-4", "usage": { "input_tokens": 10, "output_tokens": 3 } }
    }).to_string() + "\n"
    };
    let first = row("message-1");
    let second = row("message-2");
    write(&source, (first + &second).as_bytes());
    crate::synchronize_local_usage(
        &context,
        options("claude"),
        crate::LocalUsageSelection::LocalClients,
    )
    .unwrap();
    fs::write(&source, second).unwrap();
    let claude_before_retention =
        capture_local_source_watch_manifest(&context, &options("claude")).unwrap();
    let unrelated = capture_local_source_watch_manifest(&context, &options("jcode")).unwrap();
    crate::synchronize_local_usage(
        &context,
        options("claude"),
        crate::LocalUsageSelection::LocalClients,
    )
    .unwrap();
    assert!(
        claude_before_retention.check_known_sources().unwrap(),
        "retained publication must invalidate despite byte-identical live sources"
    );
    assert!(!unrelated.check_known_sources().unwrap());
    let fresh = capture_local_source_watch_manifest(&context, &options("claude")).unwrap();
    assert!(!fresh.check_known_sources().unwrap());
}

#[cfg(unix)]
#[test]
fn replaced_store_rejects_manifest_instead_of_reusing_private_metadata() {
    let home = TempDir::new().unwrap();
    let context = context(home.path(), Default::default());
    let baseline = capture_local_source_watch_manifest(&context, &options("jcode")).unwrap();
    let cache = context.usage_dir();
    let path = cache.join("source-message-cache.sqlite3");
    fs::rename(&path, cache.join("preserved.sqlite3")).unwrap();
    assert!(baseline.check_known_sources().is_err());
}

#[test]
fn excluded_dynamic_missing_tasks_do_not_become_source_ownership() {
    let home = TempDir::new().unwrap();
    let relocated = home.path().join("relocated/projects");
    let variant = home.path().join(".cc-mirror/variant/variant.json");
    write(
        &variant,
        serde_json::json!({"configDir": relocated.parent().unwrap()})
            .to_string()
            .as_bytes(),
    );
    let mut settings = scanner::ScannerSettings::default();
    settings
        .excluded_scan_paths
        .insert("claude".into(), vec![relocated.clone()]);
    let context = context(home.path(), settings);
    let baseline = capture_local_source_watch_manifest(&context, &options("claude")).unwrap();
    assert!(!owns(&baseline, &relocated));
    fs::create_dir_all(&relocated).unwrap();
    let recovered = capture_local_source_watch_manifest(&context, &options("claude")).unwrap();
    assert!(!owns(&recovered, &relocated));
    assert!(!recovered.check_known_sources().unwrap());
}

#[test]
fn vfs_probe_does_not_drop_producer_locks() {
    const CHILD_PATH: &str = "TOKSCALE_WATCH_LOCK_CHILD";
    if let Some(path) = std::env::var_os(CHILD_PATH) {
        let connection = Connection::open(PathBuf::from(path)).unwrap();
        connection
            .busy_timeout(std::time::Duration::from_millis(20))
            .unwrap();
        assert!(
            connection.execute_batch("BEGIN IMMEDIATE").is_err(),
            "manifest probe released another connection's producer lock"
        );
        return;
    }
    let home = TempDir::new().unwrap();
    let context = context(home.path(), Default::default());
    let database = context.resolve_client_path(ClientId::Zcode).unwrap();
    fs::create_dir_all(database.parent().unwrap()).unwrap();
    let producer = Connection::open(&database).unwrap();
    producer
        .execute_batch("CREATE TABLE usage(value INTEGER); BEGIN IMMEDIATE;")
        .unwrap();
    let baseline = capture_local_source_watch_manifest(&context, &options("zcode")).unwrap();
    assert!(!baseline.check_known_sources().unwrap());
    let child = std::process::Command::new(std::env::current_exe().unwrap())
        .arg("--exact")
        .arg("source_watch::tests::vfs_probe_does_not_drop_producer_locks")
        .arg("--nocapture")
        .env(CHILD_PATH, &database)
        .status()
        .unwrap();
    assert!(child.success());
    producer.execute_batch("ROLLBACK").unwrap();
}

fn changed_paths(value: LocalSourceVerification) -> (Vec<PathBuf>, Arc<LocalSourceWatchManifest>) {
    match value {
        LocalSourceVerification::Changed { paths, manifest } => (paths, manifest),
        _ => panic!("expected Changed plan"),
    }
}

#[test]
fn verify_changes_collects_file_change_with_pre_ingestion_baseline() {
    let home = TempDir::new().unwrap();
    let context = context(home.path(), Default::default());
    let session = context
        .resolve_client_path(ClientId::Jcode)
        .unwrap()
        .join("session_a.json");
    write(&session, b"{\"a\":1}");
    let baseline = capture_local_source_watch_manifest(&context, &options("jcode")).unwrap();
    assert!(matches!(
        baseline.verify_changes().unwrap(),
        LocalSourceVerification::Unchanged
    ));
    // Same size and mtime, different sampled content: metadata alone misses it.
    let modified = fs::metadata(&session).unwrap().modified().unwrap();
    fs::write(&session, b"{\"a\":2}").unwrap();
    fs::File::options()
        .write(true)
        .open(&session)
        .unwrap()
        .set_times(fs::FileTimes::new().set_modified(modified))
        .unwrap();
    assert!(baseline.check_known_sources().unwrap());
    let (paths, replacement) = changed_paths(baseline.verify_changes().unwrap());
    assert_eq!(paths, vec![session.clone()]);
    // Replacement already holds pre-ingestion observations: still clean, and a
    // late write after the read dirties it for the next check.
    assert!(!replacement.check_known_sources().unwrap());
    assert!(matches!(
        replacement.verify_changes().unwrap(),
        LocalSourceVerification::Unchanged
    ));
    fs::write(&session, b"{\"messages\":[\"late write\"]}").unwrap();
    assert!(replacement.check_known_sources().unwrap());
    // The immutable original never advanced past the first change.
    assert!(baseline.check_known_sources().unwrap());
}

#[test]
fn bounded_manifest_overlay_preserves_old_leases_and_compacts() {
    let home = TempDir::new().unwrap();
    let context = context(home.path(), Default::default());
    let root = context.resolve_client_path(ClientId::Jcode).unwrap();
    let paths: Vec<_> = (0..257)
        .map(|i| root.join(format!("session_{i:03}.json")))
        .collect();
    for path in &paths {
        write(path, b"{}");
    }
    let original = capture_local_source_watch_manifest(&context, &options("jcode")).unwrap();
    for path in &paths[..256] {
        fs::write(path, b"{ }").unwrap();
    }
    let (_, first) = changed_paths(original.verify_changes().unwrap());
    assert!(Arc::ptr_eq(&original.known, &first.known));
    assert_eq!(first.overlay.len(), 256);
    assert!(original.check_known_sources().unwrap());
    assert!(!first.check_known_sources().unwrap());
    fs::write(&paths[256], b"{ }").unwrap();
    let (_, compacted) = changed_paths(first.verify_changes().unwrap());
    assert!(!Arc::ptr_eq(&first.known, &compacted.known));
    assert!(compacted.overlay.is_empty());
    assert!(first.check_known_sources().unwrap());
    assert!(!compacted.check_known_sources().unwrap());
    fs::write(&paths[0], b"{  }").unwrap();
    assert!(compacted.check_known_sources().unwrap());
    assert!(original.check_known_sources().unwrap());
}

#[test]
fn omp_policy_comes_from_selected_scan_tasks() {
    let home = TempDir::new().unwrap();
    let context = context(home.path(), Default::default());
    let root = context.resolve_client_path(ClientId::Omp).unwrap();
    fs::create_dir_all(&root).unwrap();
    let manifest = capture_local_source_watch_manifest(&context, &options("omp")).unwrap();
    assert!(manifest
        .policy_scopes()
        .iter()
        .any(|scope| scope.path == root && scope.is_directory && scope.policy == LocalSourceWatchPolicy::JsonlOnly));
    let mut settings = scanner::ScannerSettings::default();
    settings
        .extra_scan_paths
        .insert("jcode".into(), vec![root.clone()]);
    let mixed_context = self::context(home.path(), settings);
    let mixed_options = LocalParseOptions {
        clients: Some(vec!["omp".into(), "jcode".into()]),
        ..Default::default()
    };
    let mixed = capture_local_source_watch_manifest(&mixed_context, &mixed_options).unwrap();
    assert!(mixed
        .policy_scopes()
        .iter()
        .any(|scope| scope.path == root && scope.policy == LocalSourceWatchPolicy::Unrestricted));
}

#[cfg(unix)]
#[test]
fn omp_policy_preserves_non_jsonl_symlink_target_changes() {
    let home = TempDir::new().unwrap();
    let context = context(home.path(), Default::default());
    let root = context.resolve_client_path(ClientId::Omp).unwrap();
    let target = root.join("usage.bin");
    let initial = pi_family_header().to_owned() + &pi_family_row("first", 1, 10);
    write(&target, initial.as_bytes());
    std::os::unix::fs::symlink(&target, root.join("session.jsonl")).unwrap();
    let manifest = capture_local_source_watch_manifest(&context, &options("omp")).unwrap();
    assert!(
        manifest.policy_scopes().iter().any(|scope| {
            scope.policy == LocalSourceWatchPolicy::Unrestricted
                && (scope.path == target || (scope.is_directory && target.starts_with(&scope.path)))
        }),
        "events for an admitted source's physical target must not be suppressed"
    );
    assert!(!manifest.check_known_sources().unwrap());
    write(
        &target,
        (initial + &pi_family_row("second", 2, 20)).as_bytes(),
    );
    assert!(manifest.check_known_sources().unwrap());
}

#[cfg(unix)]
#[test]
fn omp_policy_preserves_cross_root_symlink_target_changes() {
    let home = TempDir::new().unwrap();
    let home = fs::canonicalize(home.path()).unwrap();
    let target_root = home.join("omp-extra");
    let physical_root = home.join("omp-physical");
    let directory_alias = home.join("omp-directory-alias");
    fs::create_dir_all(&physical_root).unwrap();
    std::os::unix::fs::symlink(&physical_root, &directory_alias).unwrap();
    let unrelated_root = home.join("omp-unrelated");
    fs::create_dir_all(&unrelated_root).unwrap();
    let mut settings = scanner::ScannerSettings::default();
    settings.extra_scan_paths.insert(
        "omp".into(),
        vec![
            target_root.clone(),
            directory_alias.clone(),
            unrelated_root.clone(),
        ],
    );
    let context = context(&home, settings);
    let alias_root = context.resolve_client_path(ClientId::Omp).unwrap();
    let target = target_root.join("usage.bin");
    let initial = pi_family_header().to_owned() + &pi_family_row("first", 1, 10);
    write(&target, initial.as_bytes());
    let aliased_target = physical_root.join("usage.bin");
    write(&aliased_target, initial.as_bytes());
    fs::create_dir_all(&alias_root).unwrap();
    std::os::unix::fs::symlink(&target, alias_root.join("session.jsonl")).unwrap();
    std::os::unix::fs::symlink(&aliased_target, alias_root.join("second.jsonl")).unwrap();

    let manifest = capture_local_source_watch_manifest(&context, &options("omp")).unwrap();
    assert!(
        manifest.policy_scopes().iter().any(|scope| {
            scope.policy == LocalSourceWatchPolicy::Unrestricted
                && (scope.path == target || (scope.is_directory && target.starts_with(&scope.path)))
        }),
        "the physical target's events must not be suppressed"
    );
    let aliased_event = directory_alias.join("usage.bin");
    assert!(
        manifest.policy_scopes().iter().any(|scope| {
            scope.policy == LocalSourceWatchPolicy::Unrestricted
                && (scope.path == aliased_event
                    || (scope.is_directory && aliased_event.starts_with(&scope.path)))
        }),
        "a selected directory alias must not suppress its target's events"
    );
    assert!(manifest.policy_scopes().iter().any(|scope| {
        scope.path == unrelated_root && scope.is_directory && scope.policy == LocalSourceWatchPolicy::JsonlOnly
    }));
    assert!(!manifest.check_known_sources().unwrap());
    write(
        &target,
        (initial.clone() + &pi_family_row("second", 2, 20)).as_bytes(),
    );
    assert!(manifest.check_known_sources().unwrap());
    let updated = capture_local_source_watch_manifest(&context, &options("omp")).unwrap();
    assert!(!updated.check_known_sources().unwrap());
    write(
        &aliased_target,
        (initial + &pi_family_row("third", 3, 30)).as_bytes(),
    );
    assert!(updated.check_known_sources().unwrap());
}

#[cfg(unix)]
#[test]
fn omp_policy_preserves_other_producer_and_dependency_aliases() {
    for dependency in [false, true] {
        for directory_alias in [false, true] {
            let home = TempDir::new().unwrap();
            let home = fs::canonicalize(home.path()).unwrap();
            let physical = home.join("physical");
            let declared = home.join("omp-alias");
            fs::create_dir_all(&physical).unwrap();
            std::os::unix::fs::symlink(&physical, &declared).unwrap();
            let root = if directory_alias { &declared } else { &physical };
            let mut settings = scanner::ScannerSettings::default();
            settings.extra_scan_paths.insert("omp".into(), vec![root.clone()]);
            settings.extra_scan_paths.insert("jcode".into(), vec![physical.clone()]);
            let context = context(&home, settings);
            let session = context.resolve_client_path(ClientId::Jcode).unwrap().join("session_one.json");
            fs::create_dir_all(session.parent().unwrap()).unwrap();
            let target = physical.join("usage.bin-shm");
            write(&target, b"{}");
            if dependency {
                write(&session, b"{}");
                std::os::unix::fs::symlink(
                    &target,
                    crate::sessions::jcode::jcode_journal_path(&session),
                ).unwrap();
            } else {
                std::os::unix::fs::symlink(&target, &session).unwrap();
            }
            let options = LocalParseOptions {
                clients: Some(vec!["omp".into(), "jcode".into()]),
                ..Default::default()
            };
            let manifest = capture_local_source_watch_manifest(&context, &options).unwrap();
            assert!(owns(&manifest, &target));
            for event in [&target, &root.join("usage.bin-shm")] {
                assert!(manifest.policy_scopes().iter().any(|scope| {
                    scope.policy == LocalSourceWatchPolicy::Unrestricted
                        && !scope.is_directory && scope.path == *event
                }), "admitted SHM-named alias event suppressed: dependency={dependency}, directory_alias={directory_alias}, event={event:?}");
            }
            assert!(!manifest.check_known_sources().unwrap());
            write(&target, b"{\"changed\":true}");
            assert!(manifest.check_known_sources().unwrap());
        }
    }
}

#[test]
fn verify_changes_rediscovers_topology_new_delete_replace_and_wal() {
    let home = TempDir::new().unwrap();
    let context = context(home.path(), Default::default());
    let missing = capture_local_source_watch_manifest(&context, &options("jcode")).unwrap();
    // New directory children are periodic-discovery scope, not known-file dirt.
    fs::create_dir_all(context.resolve_client_path(ClientId::Jcode).unwrap()).unwrap();
    assert!(matches!(
        missing.verify_changes().unwrap(),
        LocalSourceVerification::Rediscover
    ));
    let session = context
        .resolve_client_path(ClientId::Jcode)
        .unwrap()
        .join("session_b.json");
    write(&session, b"{}");
    let baseline = capture_local_source_watch_manifest(&context, &options("jcode")).unwrap();
    // Nested new files need explicit topology discovery; metadata alone must
    // not claim detection, so only known probes participate.
    fs::write(
        context
            .resolve_client_path(ClientId::Jcode)
            .unwrap()
            .join("unseen_child.json"),
        b"{}",
    )
    .unwrap();
    assert!(matches!(
        baseline.verify_changes().unwrap(),
        LocalSourceVerification::Unchanged
    ));
    fs::remove_file(&session).unwrap();
    assert!(matches!(
        baseline.verify_changes().unwrap(),
        LocalSourceVerification::Rediscover
    ));
    write(&session, b"{}");
    let restored = capture_local_source_watch_manifest(&context, &options("jcode")).unwrap();
    let old_session = session.with_extension("preserved");
    fs::rename(&session, &old_session).unwrap();
    write(&session, b"{ }");
    assert!(matches!(
        restored.verify_changes().unwrap(),
        LocalSourceVerification::Rediscover
    ));
    let database = context.resolve_client_path(ClientId::Zcode).unwrap();
    fs::create_dir_all(database.parent().unwrap()).unwrap();
    let producer = Connection::open(&database).unwrap();
    producer.execute_batch("PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0; CREATE TABLE usage(value INTEGER); INSERT INTO usage VALUES(1);").unwrap();
    let watched = capture_local_source_watch_manifest(&context, &options("zcode")).unwrap();
    producer.execute("INSERT INTO usage VALUES(2)", []).unwrap();
    let (paths, _) = changed_paths(watched.verify_changes().unwrap());
    assert_eq!(paths, vec![database]);
}

#[test]
fn verify_changes_rediscovers_retained_drift_and_overflows_bounded_plan() {
    let home = TempDir::new().unwrap();
    let context = context(home.path(), Default::default());
    let session = context
        .resolve_client_path(ClientId::Jcode)
        .unwrap()
        .join("session_a.json");
    write(&session, b"{}");
    for index in 0..257 {
        write(
            &context
                .resolve_client_path(ClientId::Jcode)
                .unwrap()
                .join(format!("session_overflow_{index:03}.json")),
            b"{}",
        );
    }
    let baseline = capture_local_source_watch_manifest(&context, &options("jcode")).unwrap();
    for index in 0..257 {
        fs::write(
            context
                .resolve_client_path(ClientId::Jcode)
                .unwrap()
                .join(format!("session_overflow_{index:03}.json")),
            b"{ }",
        )
        .unwrap();
    }
    assert!(baseline.check_known_sources().unwrap());
    assert!(matches!(
        baseline.verify_changes().unwrap(),
        LocalSourceVerification::Rediscover
    ));
    let clean = capture_local_source_watch_manifest(&context, &options("jcode")).unwrap();
    // Retained publication invalidates despite byte-identical live sources.
    let source = context
        .resolve_client_path(ClientId::Claude)
        .unwrap()
        .join("project/session.jsonl");
    let row = |id: &str| {
        serde_json::json!({
        "type": "assistant", "timestamp": "2026-01-01T00:00:00Z", "requestId": id,
        "message": { "id": id, "model": "claude-sonnet-4", "usage": { "input_tokens": 10, "output_tokens": 3 } }
    })
        .to_string()
            + "\n"
    };
    write(&source, (row("message-1") + &row("message-2")).as_bytes());
    crate::synchronize_local_usage(
        &context,
        options("claude"),
        crate::LocalUsageSelection::LocalClients,
    )
    .unwrap();
    fs::write(&source, row("message-2")).unwrap();
    let claude_before = capture_local_source_watch_manifest(&context, &options("claude")).unwrap();
    crate::synchronize_local_usage(
        &context,
        options("claude"),
        crate::LocalUsageSelection::LocalClients,
    )
    .unwrap();
    assert!(matches!(
        claude_before.verify_changes().unwrap(),
        LocalSourceVerification::Rediscover
    ));
    assert!(matches!(
        clean.verify_changes().unwrap(),
        LocalSourceVerification::Unchanged
    ));
    assert!(clean.retained_bytes() < 1024 * 1024);
}

#[test]
fn verify_changes_rejects_unreadable_store_explicitly() {
    let home = TempDir::new().unwrap();
    let context = context(home.path(), Default::default());
    let session = context
        .resolve_client_path(ClientId::Jcode)
        .unwrap()
        .join("session_a.json");
    write(&session, b"{}");
    let baseline = capture_local_source_watch_manifest(&context, &options("jcode")).unwrap();
    assert!(matches!(
        baseline.verify_changes().unwrap(),
        LocalSourceVerification::Unchanged
    ));
    let cache = context.usage_dir();
    fs::rename(
        cache.join("source-message-cache.sqlite3"),
        cache.join("preserved.sqlite3"),
    )
    .unwrap();
    assert!(baseline.verify_changes().is_err());
}

fn incremental_claude_row(id: &str, input: i64) -> String {
    serde_json::json!({
        "type":"assistant","timestamp":"2026-01-01T00:00:00Z","requestId":id,
        "message":{"id":id,"model":"claude-sonnet-4",
            "usage":{"input_tokens":input,"output_tokens":3}}
    })
    .to_string()
        + "\n"
}

fn incremental_codex_token(total: i64) -> String {
    serde_json::json!({
        "type":"event_msg","timestamp":"2026-01-01T00:00:00Z",
        "payload":{"type":"token_count","info":{
            "total_token_usage":{"input_tokens":total*5,"output_tokens":total*2},
            "last_token_usage":{"input_tokens":5,"output_tokens":2}
        }}
    })
    .to_string()
        + "\n"
}

fn incremental_rows(snapshot: &crate::LocalUsageSnapshot) -> Vec<crate::UnifiedMessage> {
    let mut rows = Vec::new();
    crate::visit_local_usage_snapshot(
        snapshot,
        crate::LocalUsageQuery::default(),
        &|_| true,
        &mut |message| rows.push(message.clone()),
    )
    .unwrap();
    rows
}

#[test]
fn targeted_sources_match_full_ingestion_with_duplicates_and_multiple_changes() {
    for mode in [
        crate::LocalUsageSelection::Report,
        crate::LocalUsageSelection::LocalClients,
    ] {
        let home = TempDir::new().unwrap();
        let context = context(home.path(), Default::default());
        let claude = context
            .resolve_client_path(ClientId::Claude)
            .unwrap()
            .join("project/session.jsonl");
        let duplicate = claude.with_file_name("duplicate.jsonl");
        let codex = context
            .resolve_client_path(ClientId::Codex)
            .unwrap()
            .join("2026/01/01/rollout-proof.jsonl");
        let initial_claude = incremental_claude_row("first", 10);
        write(&claude, initial_claude.as_bytes());
        write(&duplicate, initial_claude.as_bytes());
        let initial_codex = concat!(
            "{\"type\":\"session_meta\",\"payload\":{\"id\":\"proof\",\"source\":\"cli\",\"cwd\":\"/fixture\",\"model_provider\":\"openai\"}}\n",
            "{\"type\":\"turn_context\",\"payload\":{\"model\":\"gpt-5.5\"}}\n"
        ).to_string() + &incremental_codex_token(1);
        write(&codex, initial_codex.as_bytes());
        let options = LocalParseOptions {
            clients: Some(vec!["claude".into(), "codex".into()]),
            ..Default::default()
        };
        let initial = crate::synchronize_local_usage(&context, options.clone(), mode).unwrap();
        assert_eq!(
            incremental_rows(&initial)
                .iter()
                .map(|message| message.tokens.total())
                .sum::<i64>(),
            20
        );
        fs::write(
            &claude,
            initial_claude + &incremental_claude_row("second", 20),
        )
        .unwrap();
        fs::write(&codex, initial_codex + &incremental_codex_token(2)).unwrap();
        let targeted = crate::try_synchronize_local_usage_sources(
            &context,
            options.clone(),
            mode,
            &initial,
            &[claude.clone(), codex.clone()],
        )
        .unwrap()
        .expect("existing primary sources are eligible");
        let observed = incremental_rows(&targeted);
        assert_eq!(
            observed
                .iter()
                .map(|message| message.tokens.total())
                .sum::<i64>(),
            50
        );
        let full = crate::synchronize_local_usage(&context, options.clone(), mode).unwrap();
        assert_eq!(
            serde_json::to_value(&observed).unwrap(),
            serde_json::to_value(incremental_rows(&full)).unwrap()
        );
        assert!(
            crate::try_synchronize_local_usage_sources(
                &context,
                options.clone(),
                mode,
                &initial,
                std::slice::from_ref(&claude),
            )
            .unwrap()
            .is_none(),
            "superseded base must not be revived"
        );
        assert!(
            crate::try_synchronize_local_usage_sources(
                &context,
                options.clone(),
                mode,
                &full,
                &[claude.with_extension("meta.json")],
            )
            .unwrap()
            .is_none(),
            "a sibling is not a primary source"
        );
        assert!(
            crate::try_synchronize_local_usage_sources(
                &context,
                self::options("claude"),
                mode,
                &full,
                std::slice::from_ref(&claude),
            )
            .unwrap()
            .is_none(),
            "changed producer scope must rediscover"
        );
        use std::io::Write;
        fs::OpenOptions::new()
            .append(true)
            .open(&codex)
            .unwrap()
            .write_all(b"{\"type\":")
            .unwrap();
        assert!(crate::try_synchronize_local_usage_sources(
            &context,
            options.clone(),
            mode,
            &full,
            &[codex],
        )
        .is_err());
        assert_eq!(
            serde_json::to_value(&observed).unwrap(),
            serde_json::to_value(incremental_rows(&full)).unwrap(),
            "failed parse keeps the last completed scope readable"
        );
    }
}

#[test]
fn targeted_claude_corrections_and_truncation_preserve_collected_usage() {
    let home = TempDir::new().unwrap();
    let context = context(home.path(), Default::default());
    let source = context
        .resolve_client_path(ClientId::Claude)
        .unwrap()
        .join("project/session.jsonl");
    write(
        &source,
        (incremental_claude_row("first", 10) + &incremental_claude_row("second", 20)).as_bytes(),
    );
    let mode = crate::LocalUsageSelection::Report;
    let initial = crate::synchronize_local_usage(&context, options("claude"), mode).unwrap();
    fs::write(&source, incremental_claude_row("second", 40)).unwrap();
    let targeted = crate::try_synchronize_local_usage_sources(
        &context,
        options("claude"),
        mode,
        &initial,
        std::slice::from_ref(&source),
    )
    .unwrap()
    .unwrap();
    let observed = incremental_rows(&targeted);
    assert_eq!(
        observed
            .iter()
            .map(|message| message.tokens.total())
            .sum::<i64>(),
        56
    );
    let full = crate::synchronize_local_usage(&context, options("claude"), mode).unwrap();
    assert_eq!(
        serde_json::to_value(&observed).unwrap(),
        serde_json::to_value(incremental_rows(&full)).unwrap()
    );
    fs::remove_file(source).unwrap();
    let retained = crate::synchronize_local_usage(&context, options("claude"), mode).unwrap();
    assert_eq!(
        incremental_rows(&retained)
            .iter()
            .map(|message| message.tokens.total())
            .sum::<i64>(),
        56
    );
}

fn pi_family_header() -> &'static str {
    "{\"type\":\"session\",\"id\":\"ses\",\"timestamp\":\"2026-01-01T00:00:00Z\",\"cwd\":\"/fixture\"}\n"
}

fn pi_family_row(id: &str, second: u32, input: i64) -> String {
    serde_json::json!({
        "type":"message","id":id,"timestamp":format!("2026-01-01T00:00:{second:02}Z"),
        "message":{"role":"assistant","model":"claude-3-5-sonnet","provider":"anthropic",
            "responseId":id,
            "usage":{"input":input,"output":4,"cacheRead":1,"cacheWrite":0,"totalTokens":input+5}}
    })
    .to_string()
        + "\n"
}

#[test]
fn unchanged_hermes_rows_keep_scope_when_empty_turn_storage_rotates() {
    for mode in [crate::LocalUsageSelection::Report, crate::LocalUsageSelection::LocalClients] {
        let home = TempDir::new().unwrap();
        let context = context(home.path(), Default::default());
        let path = context.resolve_client_path(ClientId::Hermes).unwrap();
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        let source = Connection::open(&path).unwrap();
        source.execute_batch(
            "PRAGMA journal_mode=WAL;
             CREATE TABLE sessions(id TEXT PRIMARY KEY,model TEXT,billing_provider TEXT,
               started_at REAL,message_count INTEGER,input_tokens INTEGER,output_tokens INTEGER,
               cache_read_tokens INTEGER,cache_write_tokens INTEGER,reasoning_tokens INTEGER,
               estimated_cost_usd REAL,actual_cost_usd REAL);
             INSERT INTO sessions VALUES('session','claude-3-5-sonnet','anthropic',
               1767225600,1,10,4,0,0,0,0,NULL);
             CREATE TABLE runtime_state(value INTEGER);
             INSERT INTO runtime_state VALUES(0);",
        ).unwrap();
        let opts = options("hermes");
        let sync = |selection| crate::synchronize_local_usage(&context, opts.clone(), selection).unwrap();
        sync(mode);
        let baseline = sync(mode);
        let rows = serde_json::to_value(incremental_rows(&baseline)).unwrap();
        assert_eq!(incremental_rows(&baseline)[0].tokens.input, 10);
        for _ in 0..2 {
            source.execute("UPDATE runtime_state SET value=value+1", []).unwrap();
            if mode == crate::LocalUsageSelection::Report {
                sync(crate::LocalUsageSelection::LocalClients);
            }
            let unchanged = sync(mode);
            assert_eq!(unchanged.generation(), baseline.generation(), "{mode:?}");
            assert_eq!(serde_json::to_value(incremental_rows(&unchanged)).unwrap(), rows);
        }
        source.execute("UPDATE sessions SET input_tokens=20", []).unwrap();
        let changed = sync(mode);
        assert_ne!(changed.generation(), baseline.generation());
        assert_eq!(incremental_rows(&changed)[0].tokens.input, 20);
    }
}

#[test]
fn usage_free_pi_append_preserves_published_duplicate_authority() {
    use std::io::Write;
    for targeted in [false, true] {
        let home = TempDir::new().unwrap();
        let context = context(home.path(), Default::default());
        let directory = context.resolve_client_path(ClientId::Omp).unwrap().join("project");
        let path = directory.join("a.jsonl");
        write(&path, (pi_family_header().to_owned() + &pi_family_row("shared", 1, 10)).as_bytes());
        write(&directory.join("z.jsonl"), (pi_family_header().to_owned() + &pi_family_row("shared", 1, 41)).as_bytes());
        let opts = options("omp");
        let mode = crate::LocalUsageSelection::Report;
        crate::synchronize_local_usage(&context, opts.clone(), mode).unwrap();
        let baseline = crate::synchronize_local_usage(&context, opts.clone(), mode).unwrap();
        assert_eq!(incremental_rows(&baseline).iter().map(|row| row.tokens.input).collect::<Vec<_>>(), vec![10]);
        let sync = |previous: &crate::LocalUsageSnapshot| {
            if targeted {
                crate::try_synchronize_local_usage_sources(
                    &context, opts.clone(), mode, previous, std::slice::from_ref(&path),
                ).unwrap().unwrap()
            } else {
                crate::synchronize_local_usage(&context, opts.clone(), mode).unwrap()
            }
        };
        fs::OpenOptions::new().append(true).open(&path).unwrap().write_all(
            (serde_json::json!({"type":"message","id":"user","timestamp":"2026-01-01T00:00:02Z",
                "message":{"role":"user","content":"hello"}}).to_string() + "\n").as_bytes(),
        ).unwrap();
        let unchanged = sync(&baseline);
        assert_eq!(incremental_rows(&unchanged).iter().map(|row| row.tokens.input).collect::<Vec<_>>(), vec![10]);
        assert_eq!(unchanged.generation(), baseline.generation());
        fs::OpenOptions::new().append(true).open(&path).unwrap()
            .write_all(pi_family_row("second", 3, 20).as_bytes()).unwrap();
        let changed = sync(&unchanged);
        let mut inputs = incremental_rows(&changed).iter().map(|row| row.tokens.input).collect::<Vec<_>>();
        inputs.sort_unstable();
        assert_eq!(inputs, vec![20, 41]);
        fs::OpenOptions::new().append(true).open(&path).unwrap().write_all(
            (serde_json::json!({"type":"message","id":"another-user","timestamp":"2026-01-01T00:00:04Z",
                "message":{"role":"user","content":"hello again"}}).to_string() + "\n").as_bytes(),
        ).unwrap();
        let unchanged = sync(&changed);
        let mut inputs = incremental_rows(&unchanged).iter().map(|row| row.tokens.input).collect::<Vec<_>>();
        inputs.sort_unstable();
        assert_eq!(inputs, vec![20, 41], "cursor-only parsing must not promote a cold duplicate");
        assert_eq!(unchanged.generation(), changed.generation());
        let warm = crate::synchronize_local_usage(&context, opts.clone(), mode).unwrap();
        let mut inputs = incremental_rows(&warm).iter().map(|row| row.tokens.input).collect::<Vec<_>>();
        inputs.sort_unstable();
        assert_eq!(inputs, vec![10, 20]);
    }
}

#[test]
fn usage_free_appends_keep_settled_scope_for_full_and_targeted_sync() {
    use bincode::Options;
    use std::io::Write;
    for targeted in [false, true] {
        for mode in [crate::LocalUsageSelection::Report, crate::LocalUsageSelection::LocalClients] {
            let home = TempDir::new().unwrap();
            let context = context(home.path(), Default::default());
            let path = context.resolve_client_path(ClientId::Omp).unwrap()
                .join("project/session.jsonl");
            write(&path, (pi_family_header().to_owned() + &pi_family_row("first", 1, 10)).as_bytes());
            let untouched = path.with_file_name("untouched.jsonl");
            write(&untouched, (pi_family_header().to_owned() + &pi_family_row("untouched", 1, 41)).as_bytes());
            let opts = options("omp");
            let cache = crate::message_cache::SourceMessageCache::open_from_root(Some(context.usage_dir()));
            let identity = crate::message_cache::CacheIdentity::for_client(ClientId::Omp);
            crate::synchronize_local_usage(&context, opts.clone(), mode).unwrap();
            let mut snapshot = crate::synchronize_local_usage(&context, opts.clone(), mode).unwrap();
            let sync = |previous: &crate::LocalUsageSnapshot| {
                if targeted {
                    crate::try_synchronize_local_usage_sources(
                        &context, opts.clone(), mode, previous, std::slice::from_ref(&path),
                    ).unwrap().unwrap()
                } else {
                    crate::synchronize_local_usage(&context, opts.clone(), mode).unwrap()
                }
            };
            let append = |line: &str| {
                fs::OpenOptions::new().append(true).open(&path).unwrap()
                    .write_all(line.as_bytes()).unwrap();
            };
            let user = |id: &str| serde_json::json!({
                "type":"message", "id":id, "timestamp":"2026-01-01T00:00:02Z",
                "message":{"role":"user","content":"hello"}
            }).to_string() + "\n";
            let baseline_generation = snapshot.generation();
            let baseline_rows = incremental_rows(&snapshot);
            let mut inputs = baseline_rows.iter().map(|row| row.tokens.input).collect::<Vec<_>>();
            inputs.sort_unstable();
            assert_eq!(inputs, vec![10, 41]);
            let baseline_rows = serde_json::to_value(baseline_rows).unwrap();
            let db = Connection::open(context.usage_dir().join("source-message-cache.sqlite3")).unwrap();
            let pinned: i64 = db.query_row(
                "SELECT cache_generation FROM sq_scope_sources WHERE scope_generation=?1 AND kind='cache' AND lane='omp' AND path=?2",
                rusqlite::params![baseline_generation, bincode::options().serialize(&crate::message_cache::CachedPath::from_path(&path)).unwrap()], |row| row.get(0),
            ).unwrap();
            let mut latest = cache.metadata(identity, &path).unwrap().unwrap().generation;
            db.execute_batch("CREATE TRIGGER reject_usage_free_pins BEFORE INSERT ON sq_scope_source_pins BEGIN SELECT RAISE(ABORT,'usage-free descriptor copy'); END;").unwrap();
            for id in ["user-one", "user-two"] {
                append(&user(id));
                snapshot = sync(&snapshot);
                assert_eq!(snapshot.generation(), baseline_generation, "{targeted:?} {mode:?}");
                assert_eq!(serde_json::to_value(incremental_rows(&snapshot)).unwrap(), baseline_rows);
                let metadata = cache.metadata(identity, &path).unwrap().unwrap();
                assert!(metadata.generation > latest);
                assert_eq!(metadata.pi_incremental.as_ref().unwrap().consumed_offset, metadata.fingerprint.size);
                latest = metadata.generation;
                let still_pinned: i64 = db.query_row(
                    "SELECT cache_generation FROM sq_scope_sources WHERE scope_generation=?1 AND kind='cache' AND lane='omp' AND path=?2",
                    rusqlite::params![snapshot.generation(), bincode::options().serialize(&crate::message_cache::CachedPath::from_path(&path)).unwrap()], |row| row.get(0),
                ).unwrap();
                assert_eq!(still_pinned, pinned);
            }
            db.execute_batch("DROP TRIGGER reject_usage_free_pins").unwrap();
            append(&pi_family_row("second", 3, 20));
            let changed = sync(&snapshot);
            assert_ne!(changed.generation(), baseline_generation);
            let mut inputs = incremental_rows(&changed).iter().map(|row| row.tokens.input).collect::<Vec<_>>();
            inputs.sort_unstable();
            assert_eq!(inputs, vec![10, 20, 41]);
        }
    }
}

fn pi_family_phases(
    context: &ResolvedLocalSourceContext,
    snapshot: &crate::LocalUsageSnapshot,
) -> Vec<(String, usize, i32)> {
    let db = Connection::open(context.usage_dir().join("source-message-cache.sqlite3")).unwrap();
    let mut statement = db
        .prepare("SELECT lane,source_order,phase FROM sq_scope_sources WHERE scope_generation=?1 AND kind='cache' ORDER BY lane,source_order")
        .unwrap();
    let rows = statement
        .query_map([snapshot.generation()], |row| {
            Ok((row.get(0)?, row.get(1)?, row.get(2)?))
        })
        .unwrap();
    rows.map(Result::unwrap).collect()
}

fn assert_pi_family_parity(snapshots: &[crate::LocalUsageSnapshot; 2]) {
    for query in [
        crate::LocalUsageQuery::default(),
        crate::LocalUsageQuery {
            from_ms: Some(1_767_225_602_000),
            until_ms: Some(1_767_225_605_000),
            chronological: true,
            ..Default::default()
        },
    ] {
        let rows = snapshots.each_ref().map(|snapshot| {
            let mut rows = Vec::new();
            crate::visit_local_usage_snapshot(snapshot, query, &|_| true, &mut |message| {
                rows.push(message.clone())
            })
            .unwrap();
            rows
        });
        // Byte equality also preserves f64 bits, provenance and traversal order.
        assert_eq!(
            bincode::serialize(&rows[0]).unwrap(),
            bincode::serialize(&rows[1]).unwrap()
        );
    }
    assert!(
        incremental_rows(&snapshots[0])
            .iter()
            .map(|message| message.tokens.total())
            .sum::<i64>()
            > 0,
        "empty facts cannot establish parity"
    );
}

fn pi_family_targeted_step(
    contexts: &[ResolvedLocalSourceContext; 2],
    client: &str,
    mode: crate::LocalUsageSelection,
    snapshots: &mut [crate::LocalUsageSnapshot; 2],
    path: &Path,
    contents: &str,
    warm_changed: bool,
) -> Vec<crate::UnifiedMessage> {
    let manifest = capture_local_source_watch_manifest(&contexts[0], &options(client)).unwrap();
    fs::write(path, contents).unwrap();
    let (paths, _replacement) = changed_paths(
        manifest
            .verify_hinted_changes(
                contexts[0].home_dir(),
                &[reqwest::Url::from_file_path(path).unwrap().to_string()],
            )
            .unwrap(),
    );
    assert_eq!(paths, vec![path.to_path_buf()]);
    if warm_changed {
        // Another producer may already have collected this hint. Its scope is
        // distinct, so the original scope remains current but the source is warm.
        let other_mode = if mode == crate::LocalUsageSelection::Report {
            crate::LocalUsageSelection::LocalClients
        } else {
            crate::LocalUsageSelection::Report
        };
        for context in contexts {
            crate::synchronize_local_usage(context, options(client), other_mode).unwrap();
        }
    }
    let targeted = crate::try_synchronize_local_usage_sources(
        &contexts[0],
        options(client),
        mode,
        &snapshots[0],
        &paths,
    )
    .unwrap()
    .expect("verified Pi-family primary changes must reach targeted ingestion");
    // Independent store, same sources and identical prior cache operations:
    // targeted ingestion must never warm the authoritative oracle.
    let full = crate::synchronize_local_usage(&contexts[1], options(client), mode).unwrap();
    *snapshots = [targeted, full];
    assert_pi_family_parity(snapshots);
    for context in contexts {
        let db = Connection::open(context.usage_dir().join("source-message-cache.sqlite3")).unwrap();
        let mut statement = db.prepare(
            "SELECT v.resume FROM mc_sources s JOIN mc_versions v ON v.source_id=s.id
             WHERE s.namespace IN ('pi','kimchi','senpi','omp')",
        ).unwrap();
        let resumes = statement.query_map(
            [],
            |row| row.get::<_,Option<Vec<u8>>>(0),
        ).unwrap();
        for resume in resumes {
            // Baseline readers dispatch every non-NULL current-parser resume
            // to the Codex decoder. Public Pi sync must keep that slot NULL.
            assert!(resume.unwrap().is_none());
        }
    }
    assert_eq!(
        pi_family_phases(&contexts[0], &snapshots[0]),
        pi_family_phases(&contexts[1], &snapshots[1])
    );
    incremental_rows(&snapshots[0])
}

fn pi_family_common_input(rows: &[crate::UnifiedMessage]) -> i64 {
    rows.iter()
        .find(|message| {
            message
                .dedup_key
                .as_deref()
                .is_some_and(|key| key.ends_with(":common"))
        })
        .expect("the conflicting same-key contribution must survive")
        .tokens
        .input
}

#[test]
fn targeted_pi_family_matches_full_ingestion() {
    for client in ["pi", "kimchi", "senpi", "omp"] {
        for mode in [
            crate::LocalUsageSelection::Report,
            crate::LocalUsageSelection::LocalClients,
        ] {
            for warm_base in [false, true] {
                let home = TempDir::new().unwrap();
                let contexts = ["targeted/cache", "authoritative/cache"].map(|cache| {
                    context_with_cache(home.path(), Default::default(), &home.path().join(cache))
                });
                assert_ne!(contexts[0].usage_dir(), contexts[1].usage_dir());
                let root = contexts[0]
                    .resolve_client_path(ClientId::from_str(client).unwrap())
                    .unwrap()
                    .join("project");
                let source = root.join("a.jsonl");
                let empty = root.join("m.jsonl");
                let duplicate = root.join("z.jsonl");
                let initial = pi_family_header().to_owned() + &pi_family_row("common", 1, 10);
                let duplicate_initial =
                    pi_family_header().to_owned() + &pi_family_row("common", 1, 30);
                write(&source, initial.as_bytes());
                write(&empty, pi_family_header().as_bytes());
                write(&duplicate, duplicate_initial.as_bytes());
                let scan = scanner::scan_all_clients_with_source_context(
                    &contexts[0],
                    &[client.to_owned()],
                )
                .unwrap();
                assert_eq!(
                    scan.get(ClientId::from_str(client).unwrap()),
                    &[source.clone(), empty.clone(), duplicate.clone()]
                );
                let mut snapshots = contexts.each_ref().map(|context| {
                    crate::synchronize_local_usage(context, options(client), mode).unwrap()
                });
                if warm_base {
                    snapshots = contexts.each_ref().map(|context| {
                        crate::synchronize_local_usage(context, options(client), mode).unwrap()
                    });
                }
                assert_pi_family_parity(&snapshots);
                assert_eq!(pi_family_common_input(&incremental_rows(&snapshots[0])), 10);
                let appended = initial.clone() + &pi_family_row("append", 2, 20);
                let rows = pi_family_targeted_step(
                    &contexts,
                    client,
                    mode,
                    &mut snapshots,
                    &source,
                    &appended,
                    false,
                );
                assert_eq!(
                    pi_family_common_input(&rows),
                    if mode == crate::LocalUsageSelection::Report {
                        30
                    } else {
                        10
                    }
                );
                assert_eq!(rows.len(), 2);
                let partial = appended.clone() + "{\"type\":\"message\",\"id\":";
                let rows = pi_family_targeted_step(
                    &contexts,
                    client,
                    mode,
                    &mut snapshots,
                    &source,
                    &partial,
                    false,
                );
                assert_eq!(rows.len(), 2, "partial trailing records add no facts");
                assert_eq!(
                    pi_family_common_input(&rows),
                    if mode == crate::LocalUsageSelection::Report { 30 } else { 10 },
                    "partial trailing records must preserve published duplicate authority",
                );
                let completed = appended + &pi_family_row("completed", 3, 40);
                let rows = pi_family_targeted_step(
                    &contexts,
                    client,
                    mode,
                    &mut snapshots,
                    &source,
                    &completed,
                    false,
                );
                assert_eq!(rows.len(), 3);
                let corrected = pi_family_header().to_owned()
                    + &pi_family_row("common", 1, 90)
                    + &pi_family_row("append", 2, 20)
                    + &pi_family_row("completed", 3, 40);
                let rows = pi_family_targeted_step(
                    &contexts,
                    client,
                    mode,
                    &mut snapshots,
                    &source,
                    &corrected,
                    false,
                );
                assert_eq!(
                    pi_family_common_input(&rows),
                    if mode == crate::LocalUsageSelection::Report {
                        30
                    } else {
                        90
                    }
                );
                // Previously cold a must now become warm and beat changed z.
                let changed_duplicate = duplicate_initial + &pi_family_row("later", 4, 50);
                let rows = pi_family_targeted_step(
                    &contexts,
                    client,
                    mode,
                    &mut snapshots,
                    &duplicate,
                    &changed_duplicate,
                    false,
                );
                assert_eq!(pi_family_common_input(&rows), 90);
                assert_eq!(rows.len(), 4);
                let truncated = pi_family_header().to_owned() + &pi_family_row("common", 1, 90);
                let rows = pi_family_targeted_step(
                    &contexts,
                    client,
                    mode,
                    &mut snapshots,
                    &source,
                    &truncated,
                    false,
                );
                assert_eq!(rows.len(), 4, "truncation retains collected missing keys");
                let restored = corrected + &pi_family_row("warm-hit", 4, 60);
                let rows = pi_family_targeted_step(
                    &contexts,
                    client,
                    mode,
                    &mut snapshots,
                    &source,
                    &restored,
                    true,
                );
                assert_eq!(pi_family_common_input(&rows), 90);
                assert_eq!(rows.len(), 5, "another producer's cache hit stays warm");
                let baseline =
                    capture_local_source_watch_manifest(&contexts[0], &options(client)).unwrap();
                fs::remove_file(&source).unwrap();
                assert!(matches!(
                    baseline
                        .verify_hinted_changes(
                            contexts[0].home_dir(),
                            &[reqwest::Url::from_file_path(&source).unwrap().to_string()],
                        )
                        .unwrap(),
                    LocalSourceVerification::Rediscover
                ));
                snapshots = contexts.each_ref().map(|context| {
                    crate::synchronize_local_usage(context, options(client), mode).unwrap()
                });
                assert_pi_family_parity(&snapshots);
                let retained_rows = incremental_rows(&snapshots[0]);
                // Baseline LocalClients carries family archives without the
                // live dedup tag, so a conflicting deleted copy can still be
                // counted alongside its live sibling. Preserve authoritative
                // ordered-output parity above; numeric correction is not part
                // of this performance cutover. Check unique source-free facts
                // by stable identity and token lanes instead of assuming a
                // total row count for that preexisting behavior.
                for (id, input) in [("append", 20), ("completed", 40), ("warm-hit", 60)] {
                    let key_suffix = format!(":{id}");
                    let mut facts = retained_rows.iter().filter(|message| {
                        message
                            .dedup_key
                            .as_deref()
                            .is_some_and(|key| key.ends_with(&key_suffix))
                    });
                    let fact = facts.next().expect("deleted-source usage remains readable");
                    assert!(
                        facts.next().is_none(),
                        "unique retained identity counts once"
                    );
                    assert_eq!(fact.tokens.input, input);
                    assert_eq!(fact.tokens.output, 4);
                    assert_eq!(fact.tokens.cache_read, 1);
                    assert_eq!(fact.tokens.cache_write, 0);
                    assert_eq!(fact.tokens.total(), input + 5);
                }
            }
        }
    }
}

#[test]
fn pi_family_empty_cache_reuses_verified_results_and_recovers_legacy_entries() {
    for client in [
        ClientId::Pi,
        ClientId::Kimchi,
        ClientId::Senpi,
        ClientId::Omp,
    ] {
        for mode in [
            crate::LocalUsageSelection::Report,
            crate::LocalUsageSelection::LocalClients,
        ] {
            let home = TempDir::new().unwrap();
            let context = context(home.path(), Default::default());
            let root = context.resolve_client_path(client).unwrap().join("project");
            let empty = root.join("empty.jsonl");
            let partial = root.join("partial.jsonl");
            let valid = root.join("valid.jsonl");
            let sampled_legacy = root.join("sampled-legacy.jsonl");
            let full_legacy = root.join("full-legacy.jsonl");
            write(&empty, pi_family_header().as_bytes());
            write(&partial, b"{\"type\":\"session\"");
            write(
                &valid,
                (pi_family_header().to_owned() + &pi_family_row("valid", 1, 10)).as_bytes(),
            );
            for (path, id, input) in [(&sampled_legacy, "sampled", 30), (&full_legacy, "full", 40)]
            {
                write(
                    path,
                    ("\u{feff}".to_owned() + pi_family_header() + &pi_family_row(id, 1, input))
                        .as_bytes(),
                );
            }

            let identity = crate::message_cache::CacheIdentity::for_client(client);
            let cache =
                crate::message_cache::SourceMessageCache::open_from_root(Some(context.usage_dir()));
            for (path, sampled) in [(&sampled_legacy, true), (&full_legacy, false)] {
                let fingerprint = if sampled {
                    crate::message_cache::SourceFingerprint::from_path_samples_only(path)
                } else {
                    crate::message_cache::SourceFingerprint::from_path(path)
                }
                .unwrap();
                cache
                    .write_source(
                        identity,
                        path,
                        fingerprint,
                        None,
                        None,
                        None,
                        &mut |_| {},
                        &mut |_, _| Ok(()),
                        |_| Ok(()),
                    )
                    .unwrap();
            }
            let facts = |snapshot: &crate::LocalUsageSnapshot| {
                let mut values: Vec<_> = incremental_rows(snapshot)
                    .iter()
                    .map(|message| message.tokens.input)
                    .collect();
                values.sort_unstable();
                values
            };
            let first =
                crate::synchronize_local_usage(&context, options(client.as_str()), mode).unwrap();
            assert_eq!(
                facts(&first),
                vec![10, 30, 40],
                "{client:?} must recover old empty caches"
            );
            let initial_empty = cache.metadata(identity, &empty).unwrap().unwrap();
            let initial_partial = cache.metadata(identity, &partial).unwrap().unwrap();
            let second =
                crate::synchronize_local_usage(&context, options(client.as_str()), mode).unwrap();
            let second_empty = cache.metadata(identity, &empty).unwrap().unwrap();
            let second_partial = cache.metadata(identity, &partial).unwrap().unwrap();
            assert_eq!(
                second_empty.generation, initial_empty.generation,
                "{client:?} empty result churned"
            );
            assert_eq!(
                second_partial.generation, initial_partial.generation,
                "{client:?} partial result churned"
            );
            assert!(!second_partial.pi_incremental.as_ref().unwrap().resumable);
            let third =
                crate::synchronize_local_usage(&context, options(client.as_str()), mode).unwrap();
            assert_eq!(
                third.generation(),
                second.generation(),
                "{client:?} unchanged scope churned"
            );
            assert_eq!(facts(&third), vec![10, 30, 40]);

            write(
                &empty,
                (pi_family_header().to_owned() + &pi_family_row("appended", 2, 20)).as_bytes(),
            );
            let appended = crate::try_synchronize_local_usage_sources(
                &context,
                options(client.as_str()),
                mode,
                &third,
                std::slice::from_ref(&empty),
            )
            .unwrap()
            .unwrap();
            assert_eq!(facts(&appended), vec![10, 20, 30, 40]);
            write(
                &partial,
                (pi_family_header().to_owned() + &pi_family_row("completed", 3, 50)).as_bytes(),
            );
            let completed = crate::try_synchronize_local_usage_sources(
                &context,
                options(client.as_str()),
                mode,
                &appended,
                std::slice::from_ref(&partial),
            )
            .unwrap()
            .unwrap();
            let expected = facts(&completed);
            assert_eq!(expected, vec![10, 20, 30, 40, 50]);
            let full =
                crate::synchronize_local_usage(&context, options(client.as_str()), mode).unwrap();
            assert_eq!(facts(&full), expected);
        }
    }
}

#[test]
fn pi_family_empty_cache_detects_unsampled_same_metadata_changes() {
    for client in [
        ClientId::Pi,
        ClientId::Kimchi,
        ClientId::Senpi,
        ClientId::Omp,
    ] {
        for mode in [
            crate::LocalUsageSelection::Report,
            crate::LocalUsageSelection::LocalClients,
        ] {
            let home = TempDir::new().unwrap();
            let context = context(home.path(), Default::default());
            let source = context
                .resolve_client_path(client)
                .unwrap()
                .join("project/masked.jsonl");
            let record = pi_family_row("masked", 1, 55);
            let offset = pi_family_header().len() + 16_384;
            let initial = pi_family_header().to_owned()
                + &"\n".repeat(16_384)
                + &" ".repeat(record.len() - 1)
                + "\n"
                + &"\n".repeat(120_000);
            write(&source, initial.as_bytes());
            let sample =
                crate::message_cache::SourceFingerprint::from_path_samples_only(&source).unwrap();
            assert!(crate::message_cache::sample_offsets(initial.len() as u64)
                .iter()
                .all(|(start, len)| *start + *len as u64 <= offset as u64
                    || *start >= (offset + record.len()) as u64));
            let initial_snapshot =
                crate::synchronize_local_usage(&context, options(client.as_str()), mode).unwrap();
            assert!(incremental_rows(&initial_snapshot).is_empty());
            let modified = fs::metadata(&source).unwrap().modified().unwrap();
            let mut rewritten = initial.into_bytes();
            rewritten[offset..offset + record.len()].copy_from_slice(record.as_bytes());
            fs::write(&source, rewritten).unwrap();
            fs::File::options()
                .write(true)
                .open(&source)
                .unwrap()
                .set_times(fs::FileTimes::new().set_modified(modified))
                .unwrap();
            assert_eq!(
                crate::message_cache::SourceFingerprint::from_path_samples_only(&source).unwrap(),
                sample,
                "the correction must preserve sampled metadata and bytes",
            );
            let (_, updated) =
                crate::synchronize_local_usage_with_manifest(&context, options(client.as_str()), mode)
                    .unwrap();
            let rows = incremental_rows(&updated);
            assert_eq!(rows.len(), 1);
            assert_eq!(rows[0].tokens.input, 55);
        }
    }
}

#[test]
fn combined_scan_preserves_late_nested_discovery_and_claude_aliases() {
    for mode in [
        crate::LocalUsageSelection::Report,
        crate::LocalUsageSelection::LocalClients,
    ] {
        let home = TempDir::new().unwrap();
        let root = home.path().join(".claude/projects");
        let mut settings = scanner::ScannerSettings::default();
        settings
            .extra_scan_paths
            .insert("codex".into(), vec![root.clone()]);
        let context = context(home.path(), settings);
        let first_path = root.join("project/first.jsonl");
        write(&first_path, incremental_claude_row("first", 10).as_bytes());
        let options = LocalParseOptions {
            clients: Some(vec!["claude".into(), "codex".into()]),
            ..Default::default()
        };
        let (manifest, scan) = prepare_local_source_watch_manifest(&context, &options).unwrap();
        let late = root.join("new/nested/late.jsonl");
        write(&late, incremental_claude_row("late", 20).as_bytes());
        let (old, _) = crate::ingest_local_usage_with_scan(
            &context,
            options.clients.as_ref().unwrap(),
            None,
            mode,
            false,
            Some((scan, &manifest)),
        )
        .unwrap();
        // LocalClients intentionally performs a later Claude-only ownership scan.
        let expected = if mode == crate::LocalUsageSelection::LocalClients {
            30
        } else {
            10
        };
        assert_eq!(
            incremental_rows(&old)
                .iter()
                .map(|row| row.tokens.input)
                .sum::<i64>(),
            expected
        );
        let (_, combined) =
            crate::synchronize_local_usage_with_manifest(&context, options.clone(), mode).unwrap();
        let full = crate::synchronize_local_usage(&context, options, mode).unwrap();
        let sum = |snapshot: &crate::LocalUsageSnapshot| {
            incremental_rows(snapshot)
                .iter()
                .map(|row| row.tokens.input)
                .sum::<i64>()
        };
        assert_eq!(sum(&combined), 30);
        assert_eq!(sum(&full), 30);
    }
}

#[test]
fn combined_pi_scan_preserves_late_changes() {
    for client in [ClientId::Pi, ClientId::Kimchi, ClientId::Senpi, ClientId::Omp] {
        for mode in [crate::LocalUsageSelection::Report, crate::LocalUsageSelection::LocalClients] {
            let home = TempDir::new().unwrap();
            let context = context(home.path(), Default::default());
            let source = context.resolve_client_path(client).unwrap().join("project/live.jsonl");
            let options = options(client.as_str());
            let initial = pi_family_header().to_owned() + &pi_family_row("one", 1, 10);
            write(&source, initial.as_bytes());
            let total = |snapshot: &crate::LocalUsageSnapshot| {
                incremental_rows(snapshot).iter().map(|row| row.tokens.input).sum::<i64>()
            };
            let (_, first) =
                crate::synchronize_local_usage_with_manifest(&context, options.clone(), mode).unwrap();
            assert_eq!(total(&first), 10);
            let (_, warm) =
                crate::synchronize_local_usage_with_manifest(&context, options.clone(), mode).unwrap();
            assert_eq!(total(&warm), 10);

            let capture = |scan, manifest: &LocalSourceWatchManifest| {
                crate::ingest_local_usage_with_scan(
                    &context, options.clients.as_ref().unwrap(), None, mode, false,
                    Some((scan, manifest)),
                ).unwrap().0
            };
            let (manifest, scan) = prepare_local_source_watch_manifest(&context, &options).unwrap();
            let appended = initial + &pi_family_row("two", 2, 20);
            fs::write(&source, &appended).unwrap();
            assert_eq!(total(&capture(scan, &manifest)), 30);
            assert!(manifest.check_known_sources().unwrap());

            let (manifest, scan) = prepare_local_source_watch_manifest(&context, &options).unwrap();
            let modified = fs::metadata(&source).unwrap().modified().unwrap();
            let rewritten = pi_family_header().to_owned()
                + &pi_family_row("one", 1, 40) + &pi_family_row("two", 2, 20);
            assert_eq!(rewritten.len(), appended.len());
            fs::write(&source, &rewritten).unwrap();
            fs::File::options().write(true).open(&source).unwrap()
                .set_times(fs::FileTimes::new().set_modified(modified)).unwrap();
            // An in-flight snapshot may use either verified observation, but
            // the pre-ingestion manifest must not swallow the later correction.
            assert!(matches!(total(&capture(scan, &manifest)), 30 | 60));
            assert!(manifest.check_known_sources().unwrap());
            let (_, corrected) =
                crate::synchronize_local_usage_with_manifest(&context, options.clone(), mode).unwrap();
            assert_eq!(total(&corrected), 60);

            let (manifest, scan) = prepare_local_source_watch_manifest(&context, &options).unwrap();
            let replacement = source.with_extension("replacement");
            let replaced = rewritten.replace("\"input\":40", "\"input\":70")
                .replace("\"totalTokens\":45", "\"totalTokens\":75");
            assert_eq!(replaced.len(), rewritten.len());
            fs::write(&replacement, replaced).unwrap();
            fs::File::options().write(true).open(&replacement).unwrap()
                .set_times(fs::FileTimes::new().set_modified(modified)).unwrap();
            fs::rename(&replacement, &source).unwrap();
            assert_eq!(total(&capture(scan, &manifest)), 90);
        }
    }
}

#[test]
fn cli_empty_source_recovers_usage_from_wal() {
    for mode in [
        crate::LocalUsageSelection::Report,
        crate::LocalUsageSelection::LocalClients,
    ] {
        let home = TempDir::new().unwrap();
        let context = context(home.path(), Default::default());
        let source = context
            .resolve_client_path(ClientId::AntigravityCli)
            .unwrap()
            .join("session.db");
        fs::create_dir_all(source.parent().unwrap()).unwrap();
        let db = Connection::open(&source).unwrap();
        db.execute_batch("PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0; CREATE TABLE gen_metadata(idx INTEGER, data BLOB); CREATE TABLE steps(step_type INTEGER, metadata BLOB); CREATE TABLE trajectory_metadata_blob(data BLOB);").unwrap();
        let first =
            crate::synchronize_local_usage(&context, options("antigravity-cli"), mode).unwrap();
        assert!(incremental_rows(&first).is_empty());
        // protobuf: gen_metadata.chatModel.usage.input = 55
        let blob: &[u8] = &[0x0a, 0x04, 0x22, 0x02, 0x10, 55];
        db.execute("INSERT INTO gen_metadata VALUES(1, ?1)", [blob])
            .unwrap();
        let next =
            crate::synchronize_local_usage(&context, options("antigravity-cli"), mode).unwrap();
        assert_eq!(
            incremental_rows(&next)
                .iter()
                .map(|row| row.tokens.input)
                .sum::<i64>(),
            55
        );
    }
}

#[test]
fn non_pi_empty_sources_reparse_without_generation_churn() {
    for client in [
        ClientId::Antigravity,
        ClientId::AntigravityCli,
        ClientId::Grok,
    ] {
        for mode in [
            crate::LocalUsageSelection::Report,
            crate::LocalUsageSelection::LocalClients,
        ] {
            let home = TempDir::new().unwrap();
            let context = context(home.path(), Default::default());
            let root = context.resolve_client_path(client).unwrap();
            let source = match client {
                ClientId::Antigravity => root.join("empty.jsonl"),
                ClientId::AntigravityCli => root.join("empty.db"),
                ClientId::Grok => root.join("session/updates.jsonl"),
                _ => unreachable!(),
            };
            if client == ClientId::AntigravityCli {
                fs::create_dir_all(source.parent().unwrap()).unwrap();
                let db = Connection::open(&source).unwrap();
                db.execute_batch("CREATE TABLE gen_metadata(idx INTEGER, data BLOB); CREATE TABLE steps(step_type INTEGER, metadata BLOB); CREATE TABLE trajectory_metadata_blob(data BLOB);").unwrap();
            } else {
                write(&source, b"{}\n");
            }
            let identity = crate::message_cache::CacheIdentity::for_client(client);
            let cache =
                crate::message_cache::SourceMessageCache::open_from_root(Some(context.usage_dir()));
            let first =
                crate::synchronize_local_usage(&context, options(client.as_str()), mode).unwrap();
            assert!(incremental_rows(&first).is_empty());
            let generation = cache
                .metadata(identity, &source)
                .unwrap()
                .unwrap()
                .generation;
            for _ in 0..2 {
                let next = crate::synchronize_local_usage(&context, options(client.as_str()), mode)
                    .unwrap();
                assert!(incremental_rows(&next).is_empty());
                assert_eq!(
                    cache
                        .metadata(identity, &source)
                        .unwrap()
                        .unwrap()
                        .generation,
                    generation,
                    "{client:?} {mode:?}"
                );
            }
        }
    }
}

#[test]
fn non_pi_empty_file_reparse_recovers_unsampled_same_metadata_usage() {
    for client in [ClientId::Antigravity, ClientId::Grok] {
        for mode in [
            crate::LocalUsageSelection::Report,
            crate::LocalUsageSelection::LocalClients,
        ] {
            let home = TempDir::new().unwrap();
            let context = context(home.path(), Default::default());
            let root = context.resolve_client_path(client).unwrap();
            let source = if client == ClientId::Grok {
                root.join("session/updates.jsonl")
            } else {
                root.join("empty.jsonl")
            };
            let record = if client == ClientId::Grok {
                "{\"method\":\"session/update\",\"params\":{\"sessionId\":\"s\",\"update\":{\"sessionUpdate\":\"turn_completed\",\"usage\":{\"inputTokens\":55}},\"_meta\":{\"agentTimestampMs\":1700000000000}}}\n"
            } else {
                "{\"type\":\"usage\",\"sessionId\":\"s\",\"timestamp\":1700000000000,\"modelId\":\"gemini\",\"input\":55}\n"
            };
            let offset = 16_384;
            let initial =
                "\n".repeat(offset) + &" ".repeat(record.len() - 1) + "\n" + &"\n".repeat(120_000);
            write(&source, initial.as_bytes());
            let sample =
                crate::message_cache::SourceFingerprint::from_path_samples_only(&source).unwrap();
            assert!(crate::message_cache::sample_offsets(initial.len() as u64)
                .iter()
                .all(|(start, len)| *start + *len as u64 <= offset as u64
                    || *start >= (offset + record.len()) as u64));
            let first =
                crate::synchronize_local_usage(&context, options(client.as_str()), mode).unwrap();
            assert!(incremental_rows(&first).is_empty());
            let modified = fs::metadata(&source).unwrap().modified().unwrap();
            let mut bytes = initial.into_bytes();
            bytes[offset..offset + record.len()].copy_from_slice(record.as_bytes());
            fs::write(&source, bytes).unwrap();
            fs::File::options()
                .write(true)
                .open(&source)
                .unwrap()
                .set_times(fs::FileTimes::new().set_modified(modified))
                .unwrap();
            assert_eq!(
                crate::message_cache::SourceFingerprint::from_path_samples_only(&source).unwrap(),
                sample
            );
            let next =
                crate::synchronize_local_usage(&context, options(client.as_str()), mode).unwrap();
            assert_eq!(
                incremental_rows(&next)
                    .iter()
                    .map(|row| row.tokens.input)
                    .sum::<i64>(),
                55,
                "{client:?} {mode:?}"
            );
        }
    }
}

#[test]
fn targeted_pi_family_falls_back_for_unsupported_dependencies_and_replacement() {
    for client in ["pi", "kimchi", "senpi", "omp"] {
        for mode in [
            crate::LocalUsageSelection::Report,
            crate::LocalUsageSelection::LocalClients,
        ] {
            let home = TempDir::new().unwrap();
            let context = context(home.path(), Default::default());
            let source = context
                .resolve_client_path(ClientId::from_str(client).unwrap())
                .unwrap()
                .join("project/a.jsonl");
            let claude = context
                .resolve_client_path(ClientId::Claude)
                .unwrap()
                .join("project/session.jsonl");
            let meta = claude.with_extension("meta.json");
            let unsupported = context
                .resolve_client_path(ClientId::Jcode)
                .unwrap()
                .join("session_a.json");
            let contents = pi_family_header().to_owned() + &pi_family_row("common", 1, 10);
            write(&source, contents.as_bytes());
            write(&claude, incremental_claude_row("claude", 20).as_bytes());
            write(&meta, b"{\"agentName\":\"before\"}");
            write(&unsupported, b"{\"messages\":[]}");
            let options = LocalParseOptions {
                clients: Some(vec![client.to_owned(), "claude".into(), "jcode".into()]),
                ..Default::default()
            };
            let snapshot = crate::synchronize_local_usage(&context, options.clone(), mode).unwrap();
            let before = bincode::serialize(&incremental_rows(&snapshot)).unwrap();
            for (path, contents) in [
                (&unsupported, "{\"messages\":[],\"changed\":true}"),
                (&meta, "{\"agentName\":\"after\"}"),
            ] {
                let baseline = capture_local_source_watch_manifest(&context, &options).unwrap();
                fs::write(path, contents).unwrap();
                let (paths, _) = changed_paths(
                    baseline
                        .verify_hinted_changes(
                            context.home_dir(),
                            &[reqwest::Url::from_file_path(path).unwrap().to_string()],
                        )
                        .unwrap(),
                );
                assert!(
                    crate::try_synchronize_local_usage_sources(
                        &context,
                        options.clone(),
                        mode,
                        &snapshot,
                        &paths,
                    )
                    .unwrap()
                    .is_none(),
                    "unsupported primary and dependency-only hints must use full ingestion"
                );
                assert_eq!(
                    before,
                    bincode::serialize(&incremental_rows(&snapshot)).unwrap()
                );
            }
            let baseline = capture_local_source_watch_manifest(&context, &options).unwrap();
            fs::write(&meta, b"{\"agentName\":\"late\"}").unwrap();
            fs::write(&claude, incremental_claude_row("claude", 40)).unwrap();
            assert!(
                matches!(
                    baseline
                        .verify_hinted_changes(
                            context.home_dir(),
                            &[reqwest::Url::from_file_path(&claude).unwrap().to_string()],
                        )
                        .unwrap(),
                    LocalSourceVerification::Rediscover
                ),
                "a named primary cannot hide changed parser dependencies"
            );
            let baseline = capture_local_source_watch_manifest(&context, &options).unwrap();
            fs::rename(&source, source.with_extension("preserved")).unwrap();
            write(&source, contents.as_bytes());
            assert!(
                matches!(
                    baseline
                        .verify_hinted_changes(
                            context.home_dir(),
                            &[reqwest::Url::from_file_path(&source).unwrap().to_string()],
                        )
                        .unwrap(),
                    LocalSourceVerification::Rediscover
                ),
                "a replacement inode is not an eligible append"
            );
            assert_eq!(
                before,
                bincode::serialize(&incremental_rows(&snapshot)).unwrap()
            );
        }
    }
}

#[cfg(unix)]
#[test]
fn targeted_pi_family_read_failure_keeps_last_good_scope() {
    use std::os::unix::fs::PermissionsExt;
    for client in ["pi", "kimchi", "senpi", "omp"] {
        for mode in [
            crate::LocalUsageSelection::Report,
            crate::LocalUsageSelection::LocalClients,
        ] {
            let home = TempDir::new().unwrap();
            let context = context(home.path(), Default::default());
            let source = context
                .resolve_client_path(ClientId::from_str(client).unwrap())
                .unwrap()
                .join("project/a.jsonl");
            let contents = pi_family_header().to_owned() + &pi_family_row("common", 1, 10);
            write(&source, contents.as_bytes());
            let snapshot = crate::synchronize_local_usage(&context, options(client), mode).unwrap();
            let before = bincode::serialize(&incremental_rows(&snapshot)).unwrap();
            assert_eq!(pi_family_common_input(&incremental_rows(&snapshot)), 10);
            let baseline = capture_local_source_watch_manifest(&context, &options(client)).unwrap();
            fs::write(&source, contents + &pi_family_row("append", 2, 20)).unwrap();
            let (paths, _) = changed_paths(
                baseline
                    .verify_hinted_changes(
                        context.home_dir(),
                        &[reqwest::Url::from_file_path(&source).unwrap().to_string()],
                    )
                    .unwrap(),
            );
            let permissions = fs::metadata(&source).unwrap().permissions();
            fs::set_permissions(&source, fs::Permissions::from_mode(0o0)).unwrap();
            let failed = crate::try_synchronize_local_usage_sources(
                &context,
                options(client),
                mode,
                &snapshot,
                &paths,
            );
            fs::set_permissions(&source, permissions).unwrap();
            assert!(
                failed.is_err(),
                "read failure must not publish partial facts"
            );
            assert_eq!(
                before,
                bincode::serialize(&incremental_rows(&snapshot)).unwrap(),
                "the previous immutable publication remains readable"
            );
            assert!(
                crate::try_synchronize_local_usage_sources(
                    &context,
                    options(client),
                    mode,
                    &snapshot,
                    &paths,
                )
                .unwrap()
                .is_some(),
                "a failed staging attempt must not retire the last-good base"
            );
        }
    }
}
