#![allow(clippy::unwrap_used, clippy::expect_used)]

use {serde_json::Value, std::fs};

fn args(list: &[&str]) -> Vec<String> {
    list.iter().map(|s| (*s).to_owned()).collect()
}

#[test]
fn recognizes_vault_cli_commands_and_leaves_gui_flags_alone() {
    assert!(moonbase::cli::is_command(&args(&["scan"])));
    assert!(moonbase::cli::is_command(&args(&[
        "--vault", "/tmp/v", "search", "memory",
    ])));
    assert!(moonbase::cli::is_command(&args(&["cli", "tags"])));
    assert!(!moonbase::cli::is_command(&args(&[])));
    assert!(!moonbase::cli::is_command(&args(&["--check", "--no-user"])));
    assert!(!moonbase::cli::is_command(&args(&["bundle", "dist"])));
}

#[test]
fn cli_scans_searches_and_reads_a_vault() {
    let dir = tempfile::tempdir().unwrap();
    let notes = dir.path().join("notes");
    fs::create_dir_all(&notes).unwrap();
    fs::write(
        notes.join("Spaced repetition.md"),
        "---\ntags: [learning]\n---\nPairs well with [[Forgetting curve]].\n",
    )
    .unwrap();
    fs::write(
        notes.join("Forgetting curve.md"),
        "Recall decays until [[Spaced repetition]] interrupts it.\n",
    )
    .unwrap();

    let vault = dir.path().to_str().unwrap();

    let scan: Value =
        serde_json::from_str(&moonbase::cli::run_json(&args(&["--vault", vault, "scan"])).unwrap())
            .unwrap();
    assert_eq!(scan.get("files").and_then(Value::as_u64), Some(2));
    assert_eq!(scan.get("parsed").and_then(Value::as_u64), Some(2));

    let search: Value = serde_json::from_str(
        &moonbase::cli::run_json(&args(&["--vault", vault, "search", "tag:learning"])).unwrap(),
    )
    .unwrap();
    assert_eq!(search.as_array().unwrap().len(), 1);
    assert_eq!(
        search[0]["path"].as_str(),
        Some("notes/Spaced repetition.md")
    );

    let backlinks: Value = serde_json::from_str(
        &moonbase::cli::run_json(&args(&[
            "--vault",
            vault,
            "backlinks",
            "notes/Spaced repetition.md",
        ]))
        .unwrap(),
    )
    .unwrap();
    assert_eq!(backlinks.as_array().unwrap().len(), 1);
    assert_eq!(
        backlinks[0]["path"].as_str(),
        Some("notes/Forgetting curve.md")
    );

    let read: Value = serde_json::from_str(
        &moonbase::cli::run_json(&args(&[
            "--vault",
            vault,
            "read",
            "notes/Spaced repetition.md",
        ]))
        .unwrap(),
    )
    .unwrap();
    assert!(
        read["text"]
            .as_str()
            .unwrap()
            .contains("[[Forgetting curve]]")
    );
}

#[test]
fn cli_handles_types_relations_history_graph_and_binary_ingest() {
    let dir = tempfile::tempdir().unwrap();
    let notes = dir.path().join("notes");
    fs::create_dir_all(&notes).unwrap();
    fs::write(
        notes.join("Alice.md"),
        "---\ntype: person\n---\nResearcher.\n",
    )
    .unwrap();
    fs::write(
        notes.join("Apollo.md"),
        "---\ntype: project\n---\nInitial project note.\n",
    )
    .unwrap();

    let vault = dir.path().to_str().unwrap();

    // Link Apollo -> Alice via `founder`, then query types, relations, graph, history, locks.
    let _ = moonbase::cli::run_json(&args(&[
        "--vault",
        vault,
        "link",
        "notes/Apollo.md",
        "founder",
        "Alice",
    ]))
    .unwrap();

    let types: Value = serde_json::from_str(
        &moonbase::cli::run_json(&args(&["--vault", vault, "types"])).unwrap(),
    )
    .unwrap();
    assert_eq!(types.as_array().unwrap().len(), 2);

    let rels: Value = serde_json::from_str(
        &moonbase::cli::run_json(&args(&["--vault", vault, "relations", "notes/Apollo.md"]))
            .unwrap(),
    )
    .unwrap();
    assert_eq!(rels["out"][0]["property"].as_str(), Some("founder"));

    let graph: Value = serde_json::from_str(
        &moonbase::cli::run_json(&args(&["--vault", vault, "graph", "notes/Apollo.md"])).unwrap(),
    )
    .unwrap();
    assert_eq!(graph["total"].as_u64(), Some(1));

    let history: Value = serde_json::from_str(
        &moonbase::cli::run_json(&args(&["--vault", vault, "history", "notes/Apollo.md"])).unwrap(),
    )
    .unwrap();
    assert!(history.as_array().unwrap().len() >= 2);

    let locks: Value = serde_json::from_str(
        &moonbase::cli::run_json(&args(&["--vault", vault, "locks", "notes/Apollo.md"])).unwrap(),
    )
    .unwrap();
    assert!(
        locks["properties"]
            .as_array()
            .unwrap()
            .iter()
            .any(|p| p.as_str() == Some("founder"))
    );

    // Ingest a binary file and verify it appears in `files`.
    let sample_pdf = dir.path().join("sample.pdf");
    fs::write(&sample_pdf, b"%PDF-1.4 cli test").unwrap();
    let ingested: Value = serde_json::from_str(
        &moonbase::cli::run_json(&args(&[
            "--vault",
            vault,
            "ingest",
            sample_pdf.to_str().unwrap(),
            "Sample Paper",
        ]))
        .unwrap(),
    )
    .unwrap();
    assert!(
        ingested["source_path"]
            .as_str()
            .unwrap()
            .starts_with("raw/")
    );

    let files: Value = serde_json::from_str(
        &moonbase::cli::run_json(&args(&["--vault", vault, "files"])).unwrap(),
    )
    .unwrap();
    assert_eq!(files.as_array().unwrap().len(), 1);
}
