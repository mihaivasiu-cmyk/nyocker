//! Copies the iOS app's spots and venue art into the web UI, so both apps share one source of truth.

use std::fs;
use std::path::Path;

fn main() {
    let repo = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
    let data = Path::new(env!("CARGO_MANIFEST_DIR")).join("../web/data");
    fs::create_dir_all(&data).expect("create web/data");

    let files = [
        ("Nyocker/content.json", "content.json"),
        ("Nyocker/discover.json", "discover.json"),
        ("Nyocker/Assets.xcassets/kerge-hero.imageset/kerge-hero.jpg", "kerge-hero.jpg"),
        ("Nyocker/Assets.xcassets/kerge-pin.imageset/kerge-pin.png", "kerge-pin.png"),
        ("Nyocker/Assets.xcassets/underbar.imageset/underbar.png", "underbar.png"),
        ("Nyocker/Assets.xcassets/so.imageset/so.png", "so.png"),
        // Saved copies of the live feeds, shown until the network answers.
        ("docs/news.json", "news.json"),
        ("docs/events.json", "events.json"),
    ];
    // Every Discover hero but Kerge's (listed above).
    let assets = repo.join("Nyocker/Assets.xcassets");
    println!("cargo:rerun-if-changed={}", assets.display());
    for entry in fs::read_dir(&assets).expect("read Assets.xcassets").flatten() {
        let name = entry.file_name().to_string_lossy().into_owned();
        if let Some(id) = name.strip_suffix("-hero.imageset") {
            if id != "kerge" {
                let jpg = format!("{id}-hero.jpg");
                fs::copy(entry.path().join(&jpg), data.join(&jpg)).unwrap_or_else(|e| panic!("copy {jpg}: {e}"));
            }
        }
    }
    // Archive and present-day photos (fetched by pipeline/fetch_archive.py, not committed), plus a list of
    // the ones present, so the gallery only shows pictures that made it into this build.
    let photos = data.join("photos");
    fs::create_dir_all(&photos).expect("create web/data/photos");
    let mut present = Vec::new();
    for entry in fs::read_dir(&assets).expect("read Assets.xcassets").flatten() {
        let name = entry.file_name().to_string_lossy().into_owned();
        if let Some(id) = name.strip_suffix(".imageset") {
            if id.starts_with("archive-") || id.starts_with("photo-") {
                let jpg = format!("{id}.jpg");
                if fs::copy(entry.path().join(&jpg), photos.join(&jpg)).is_ok() {
                    present.push(format!("\"{id}\""));
                }
            }
        }
    }
    present.sort();
    fs::write(photos.join("index.json"), format!("[{}]\n", present.join(","))).expect("write photos/index.json");

    for (from, to) in files {
        let from = repo.join(from);
        println!("cargo:rerun-if-changed={}", from.display());
        fs::copy(&from, data.join(to)).unwrap_or_else(|e| panic!("copy {}: {e}", from.display()));
    }

    tauri_build::build();
}
