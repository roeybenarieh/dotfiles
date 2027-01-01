use std::collections::BTreeSet;
use std::fs;
use std::sync::mpsc::Receiver;
use std::time::Duration;

use inotify::EventOwned;

use super::Watcher;
use crate::tests::{set, TempDir};

/// A watched home folder, with OpenChamber's data folder beside it.
struct Watched {
    temp: TempDir,
    watcher: Watcher,
    events: Receiver<EventOwned>,
    /// What the first scan found.
    found: BTreeSet<String>,
}

impl Watched {
    fn new(files: &[&str]) -> Self {
        Self::prepared(|temp| {
            for file in files {
                temp.write(file, "{}");
            }
        })
    }

    fn prepared(prepare: impl FnOnce(&TempDir)) -> Self {
        let temp = TempDir::new();
        fs::create_dir_all(temp.0.join("home")).unwrap();
        fs::create_dir_all(temp.0.join("data")).unwrap();
        prepare(&temp);
        let (mut watcher, events) = Watcher::new(temp.0.join("home"), temp.0.join("data")).unwrap();
        let found = relative(&temp, watcher.rescan());
        Self {
            temp,
            watcher,
            events,
            found,
        }
    }

    /// The folders to check because of what happened since the last call.
    fn changes(&mut self) -> BTreeSet<String> {
        while let Ok(event) = self.events.recv_timeout(Duration::from_millis(300)) {
            self.watcher.note(event);
        }
        relative(&self.temp, self.watcher.take_changed())
    }

    fn rename(&self, from: &str, to: &str) {
        fs::rename(self.temp.0.join(from), self.temp.0.join(to)).unwrap();
    }
}

fn relative(temp: &TempDir, folders: BTreeSet<String>) -> BTreeSet<String> {
    let home = format!("{}/", temp.0.join("home").display());
    folders
        .iter()
        .map(|folder| folder.strip_prefix(&home).unwrap_or(folder).to_owned())
        .collect()
}

#[test]
fn checks_configured_folders_and_the_checkouts_under_them() {
    let home = Watched::new(&[
        "home/tool/opencode.json",
        "home/.dotfiles/opencode.jsonc",
        "home/other/.opencode/package.json",
        "home/shared/opencode.json",
        "home/shared/repo/.git/HEAD",
        "home/shared/notes/todo.txt",
        "home/plain/.git/HEAD",
    ]);
    assert_eq!(
        home.found,
        set(&["tool", ".dotfiles", "other", "shared", "shared/repo"])
    );
}

#[test]
fn skips_dependencies_caches_and_hidden_folders_that_are_not_projects() {
    let home = Watched::new(&[
        "home/app/node_modules/dependency/opencode.json",
        "home/.cache/thing/opencode.json",
        "home/.config/app/opencode.json",
    ]);
    assert_eq!(home.found, set(&[]));
}

#[test]
fn stops_at_the_depth_limit() {
    let home = Watched::new(&[
        "home/1/2/3/4/5/6/opencode.json",
        "home/a/b/c/d/e/f/g/opencode.json",
    ]);
    assert_eq!(home.found, set(&["1/2/3/4/5/6"]));
}

#[test]
fn treats_the_home_folders_own_configuration_as_the_users() {
    let mut home = Watched::new(&[
        "home/opencode.json",
        "home/.opencode/plan/one.md",
        "home/repo/.git/HEAD",
    ]);
    assert_eq!(home.found, set(&[]));
    home.temp.write("home/.opencode/plan/two.md", "");
    home.temp.write("home/opencode.json", "[]");
    assert_eq!(home.changes(), set(&[]));
}

#[test]
fn includes_worktrees_and_registered_projects() {
    let home = Watched::prepared(|temp| {
        temp.write(
            "home/.local/share/opencode/worktree/abc/work-1/opencode.json",
            "{}",
        );
        temp.write(
            "data/settings.json",
            r#"{"projects":[{"path":"/elsewhere/project"}]}"#,
        );
    });
    assert_eq!(
        home.found,
        set(&[
            ".local/share/opencode/worktree/abc/work-1",
            "/elsewhere/project"
        ])
    );
}

#[test]
fn notices_a_changed_configuration() {
    let mut home = Watched::new(&["home/tool/opencode.json"]);
    home.temp.write("home/tool/opencode.json", "[]");
    assert_eq!(home.changes(), set(&["tool"]));
}

#[test]
fn notices_a_new_configuration_and_the_checkouts_it_reaches() {
    let mut home = Watched::new(&["home/shared/repo/.git/HEAD"]);
    home.temp.write("home/shared/opencode.json", "{}");
    assert_eq!(home.changes(), set(&["shared", "shared/repo"]));
}

#[test]
fn notices_a_plugin_change_inside_opencode() {
    let mut home = Watched::new(&["home/app/.opencode/plugin/hook.ts"]);
    home.temp
        .write("home/app/.opencode/plugin/hook.ts", "changed");
    assert_eq!(home.changes(), set(&["app"]));
}

#[test]
fn notices_a_new_project_folder() {
    let mut home = Watched::new(&[]);
    home.temp.write("home/cloned/project/opencode.json", "{}");
    assert_eq!(home.changes(), set(&["cloned/project"]));
}

#[test]
fn notices_a_new_worktree() {
    let mut home = Watched::new(&[]);
    home.temp.write(
        "home/.local/share/opencode/worktree/abc/work-1/opencode.json",
        "{}",
    );
    assert_eq!(
        home.changes(),
        set(&[".local/share/opencode/worktree/abc/work-1"])
    );
}

#[test]
fn follows_folders_moved_in_and_renamed() {
    let mut home = Watched::new(&["staging/repo/opencode.json"]);
    home.rename("staging/repo", "home/repo");
    assert_eq!(home.changes(), set(&["repo"]));
    home.rename("home/repo", "home/renamed");
    assert_eq!(home.changes(), set(&["renamed"]));
    home.temp.write("home/renamed/opencode.json", "[]");
    assert_eq!(home.changes(), set(&["renamed"]));
    home.rename("home/renamed", "staging/repo");
    home.temp.write("staging/repo/opencode.json", "{}");
    assert_eq!(home.changes(), set(&[]));
}

#[test]
fn notices_a_project_added_in_openchamber() {
    let mut home = Watched::new(&[]);
    let settings = r#"{"projects":[{"path":"/elsewhere/project"}]}"#;
    home.temp.write("data/settings.json", settings);
    assert_eq!(home.changes(), set(&["/elsewhere/project"]));
    home.temp.write("data/settings.json", settings);
    assert_eq!(home.changes(), set(&[]));
}

#[test]
fn ignores_changes_that_cannot_matter() {
    let mut home = Watched::new(&["home/tool/opencode.json", "home/tool/src/main.rs"]);
    home.temp.write("home/tool/src/main.rs", "fn main() {}");
    home.temp.write("home/tool/src/new.rs", "");
    home.temp
        .write("home/tool/node_modules/pkg/opencode.json", "{}");
    home.temp.write("home/tool/build/output", "");
    assert_eq!(home.changes(), set(&[]));
}
