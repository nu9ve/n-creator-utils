//! A writer for the test across languages: `writer <profiles.json> <prefix> <count>`.
//!
//! For i in 0..count it adds the entry `<prefix><i>` to profile `e64` and creates profile `<prefix>p<i>`,
//! each as its own change under the lock, while another language writes the same file
//! (swift/Tests/Nu9veProfilesTests, run by scripts/check-swift.sh). Prints `ok` at the end.

use nu9ve_profiles::{change, create_profile_change, upsert_app_change};
use std::path::PathBuf;

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let [_, path, prefix, count] = args.as_slice() else {
        eprintln!("usage: writer <profiles.json> <prefix> <count>");
        std::process::exit(2);
    };
    let path = PathBuf::from(path);
    let count: usize = count.parse().expect("count");
    for i in 0..count {
        let app = format!("{prefix}{i}");
        change(
            &path,
            &upsert_app_change("e64", &app, &format!("/qa/{app}"), false, None),
            None,
        )
        .unwrap_or_else(|e| panic!("{app}: {e}"));
        change(
            &path,
            &create_profile_change(&format!("{prefix}p{i}"), "P", "team"),
            None,
        )
        .unwrap_or_else(|e| panic!("{app}: {e}"));
    }
    println!("ok");
}
