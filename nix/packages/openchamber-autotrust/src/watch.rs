//! Finds the folders OpenChamber could pause, and watches for changes to them.
//!
//! A folder can be paused when it, or a folder above it, holds an OpenCode
//! configuration. Projects registered in OpenChamber are always checked.

use std::collections::{BTreeSet, HashMap};
use std::ffi::OsStr;
use std::io::{self, ErrorKind};
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};
use std::sync::mpsc::{self, Receiver};
use std::{fs, mem, thread};

use inotify::{EventMask, EventOwned, Inotify, WatchDescriptor, WatchMask, Watches};
use serde::Deserialize;

const MAX_DEPTH: usize = 6;
/// Levels walked inside a `.opencode` folder, which holds plugins and agents.
const CONFIG_DEPTH: usize = 4;
const CONFIG: &[&str] = &[".opencode", "opencode.json", "opencode.jsonc"];
/// Dependencies, caches and Git's own files.
const SKIPPED: &[&str] = &[
    ".cache",
    ".cargo",
    ".git",
    ".local",
    ".npm",
    ".rustup",
    ".stversions",
    ".venv",
    "__pycache__",
    "node_modules",
    "target",
    "venv",
];
/// Under `.local`, so it is not reached by the walk of the home folder.
const WORKTREES: &str = ".local/share/opencode/worktree";
const EVENTS: WatchMask = WatchMask::CREATE
    .union(WatchMask::CLOSE_WRITE)
    .union(WatchMask::DELETE)
    .union(WatchMask::MOVED_FROM)
    .union(WatchMask::MOVED_TO)
    .union(WatchMask::ONLYDIR);

/// Where a watched folder stands in the walk.
#[derive(Clone)]
struct Place {
    /// How many levels below it are still walked.
    depth: usize,
    /// A folder above it holds an OpenCode configuration.
    inherits: bool,
    /// The folder whose `.opencode` it is, or is inside of.
    config_of: Option<PathBuf>,
}

impl Place {
    fn top() -> Self {
        Self {
            depth: MAX_DEPTH,
            inherits: false,
            config_of: None,
        }
    }
}

#[derive(Deserialize)]
struct Settings {
    projects: Vec<Project>,
}

#[derive(Deserialize)]
struct Project {
    path: String,
}

fn registered_projects(data_dir: &Path) -> BTreeSet<String> {
    let Ok(text) = fs::read_to_string(data_dir.join("settings.json")) else {
        return BTreeSet::new();
    };
    let Ok(settings) = serde_json::from_str::<Settings>(&text) else {
        return BTreeSet::new();
    };
    settings
        .projects
        .into_iter()
        .map(|project| project.path)
        .collect()
}

fn is_one_of(name: &OsStr, names: &[&str]) -> bool {
    names.iter().any(|other| name == *other)
}

fn is_configured(folder: &Path) -> bool {
    CONFIG.iter().any(|name| folder.join(name).exists())
}

pub(crate) struct Watcher {
    home: PathBuf,
    data_dir: PathBuf,
    watches: Watches,
    paths: HashMap<WatchDescriptor, PathBuf>,
    places: HashMap<PathBuf, Place>,
    projects: BTreeSet<String>,
    /// Folders to check, found since `take_changed`.
    found: BTreeSet<String>,
    /// Folders whose configuration changed since `take_changed`.
    reconfigured: BTreeSet<PathBuf>,
    warned: bool,
}

impl Watcher {
    /// The watcher, and the events to hand to `note`.
    pub(crate) fn new(
        home: PathBuf,
        data_dir: PathBuf,
    ) -> io::Result<(Self, Receiver<EventOwned>)> {
        let mut inotify = Inotify::init()?;
        let watcher = Self {
            home,
            data_dir,
            watches: inotify.watches(),
            paths: HashMap::new(),
            places: HashMap::new(),
            projects: BTreeSet::new(),
            found: BTreeSet::new(),
            reconfigured: BTreeSet::new(),
            warned: false,
        };
        let (sender, events) = mpsc::channel();
        // Reading blocks, so it has its own thread and the caller can time out.
        thread::spawn(move || {
            let mut buffer = [0; 16 * 1024];
            loop {
                let read = match inotify.read_events_blocking(&mut buffer) {
                    Ok(read) => read,
                    Err(error) => return eprintln!("Cannot read file events: {error}"),
                };
                for event in read {
                    if sender.send(event.to_owned()).is_err() {
                        return;
                    }
                }
            }
        });
        Ok((watcher, events))
    }

    /// Walks everything again, returning every folder to check.
    pub(crate) fn rescan(&mut self) -> BTreeSet<String> {
        self.scan();
        mem::take(&mut self.found)
    }

    fn scan(&mut self) {
        self.paths.clear();
        self.places.clear();
        self.projects.clear();
        self.reconfigured.clear();
        let worktrees = self.home.join(WORKTREES);
        // OpenCode makes it with its first worktree; watching needs it now.
        let _ = fs::create_dir_all(&worktrees);
        self.walk(worktrees, Place::top());
        self.walk(self.home.clone(), Place::top());
        self.watch(&self.data_dir.clone());
        self.add_projects();
    }

    /// Takes in one event. `take_changed` returns what it amounts to.
    pub(crate) fn note(&mut self, event: EventOwned) {
        if event.mask.contains(EventMask::Q_OVERFLOW) {
            // Events were lost, so anything may have changed.
            self.scan();
            return;
        }
        if event.mask.contains(EventMask::IGNORED) {
            self.paths.remove(&event.wd);
            return;
        }
        let (Some(folder), Some(name)) = (self.paths.get(&event.wd).cloned(), event.name) else {
            return;
        };
        if folder == self.data_dir && name == "settings.json" {
            self.add_projects();
        }
        let Some(place) = self.places.get(&folder).cloned() else {
            return;
        };
        let path = folder.join(&name);
        let is_dir = event.mask.contains(EventMask::ISDIR);
        if is_dir && event.mask.contains(EventMask::MOVED_FROM) {
            self.forget(&path);
        }
        let configuration = is_one_of(&name, CONFIG) || name == ".git";
        if place.config_of.is_some() || (configuration && folder != self.home) {
            self.reconfigured.insert(place.config_of.unwrap_or(folder));
        } else if is_dir
            && event
                .mask
                .intersects(EventMask::CREATE | EventMask::MOVED_TO)
        {
            // Walked at once, so that what is made inside it is seen too.
            let inherits = place.inherits || (folder != self.home && is_configured(&folder));
            if let Some(child) = self.child(&folder, &place, &path, inherits) {
                self.walk(path, child);
            }
        }
    }

    /// The folders to check because of the events noted since the last call.
    pub(crate) fn take_changed(&mut self) -> BTreeSet<String> {
        for folder in mem::take(&mut self.reconfigured) {
            // The folders below inherit the configuration, so they count too.
            let below = self
                .projects
                .iter()
                .filter(|project| Path::new(project).starts_with(&folder));
            self.found.extend(below.cloned());
            if let Some(place) = self.places.get(&folder).cloned() {
                self.walk(folder, place);
            }
        }
        mem::take(&mut self.found)
    }

    /// Watches `top` and the folders below it, noting those to check.
    fn walk(&mut self, top: PathBuf, place: Place) {
        let mut pending = vec![(top, place)];
        while let Some((folder, place)) = pending.pop() {
            // Watched before it is read, so nothing made in between is missed.
            self.watch(&folder);
            let Ok(entries) = fs::read_dir(&folder) else {
                continue;
            };
            let entries: Vec<_> = entries.flatten().collect();
            let holds = |names: &[&str]| {
                entries
                    .iter()
                    .any(|entry| is_one_of(&entry.file_name(), names))
            };
            // OpenCode reads the home folder's configuration as the user's own.
            let configured = folder != self.home && holds(CONFIG);
            let inherits = place.inherits || configured;
            if place.config_of.is_none() && (configured || (place.inherits && holds(&[".git"]))) {
                self.found.extend(folder.to_str().map(str::to_owned));
            }
            for entry in &entries {
                if !entry.file_type().is_ok_and(|kind| kind.is_dir()) {
                    continue;
                }
                let path = entry.path();
                if let Some(child) = self.child(&folder, &place, &path, inherits) {
                    pending.push((path, child));
                }
            }
            self.places.insert(folder, place);
        }
    }

    /// Where the subfolder `path` of `parent` stands, or None if not walked.
    fn child(&self, parent: &Path, place: &Place, path: &Path, inherits: bool) -> Option<Place> {
        let name = path.file_name()?;
        if is_one_of(name, SKIPPED) {
            return None;
        }
        if name == ".opencode" {
            return (parent != self.home).then(|| Place {
                depth: CONFIG_DEPTH,
                inherits: false,
                config_of: Some(parent.to_path_buf()),
            });
        }
        let depth = place.depth.checked_sub(1)?;
        let inside_config = place.config_of.is_some();
        // Other hidden folders hold application state, unless they are projects.
        let hidden = name.as_bytes().starts_with(b".");
        if hidden && !inside_config && !path.join(".git").exists() && !is_configured(path) {
            return None;
        }
        Some(Place {
            depth,
            inherits: inherits && !inside_config,
            config_of: place.config_of.clone(),
        })
    }

    fn watch(&mut self, folder: &Path) {
        match self.watches.add(folder, EVENTS) {
            Ok(watch) => {
                self.paths.insert(watch, folder.to_path_buf());
            }
            // Gone already, or not ours to read.
            Err(error)
                if matches!(
                    error.kind(),
                    ErrorKind::NotFound | ErrorKind::PermissionDenied
                ) => {}
            Err(error) => {
                if !mem::replace(&mut self.warned, true) {
                    let folder = folder.display();
                    eprintln!("Cannot watch {folder}: {error}; the periodic check covers it");
                }
            }
        }
    }

    /// Stops watching a folder that was moved away, and those below it.
    fn forget(&mut self, moved: &Path) {
        let gone: Vec<_> = self
            .paths
            .iter()
            .filter(|(_, path)| path.starts_with(moved))
            .map(|(watch, _)| watch.clone())
            .collect();
        for watch in gone {
            if let Some(path) = self.paths.remove(&watch) {
                self.places.remove(&path);
            }
            let _ = self.watches.remove(watch);
        }
    }

    /// Adds the projects registered in OpenChamber since the last look.
    fn add_projects(&mut self) {
        let projects = registered_projects(&self.data_dir);
        let added: Vec<String> = projects.difference(&self.projects).cloned().collect();
        self.projects = projects;
        for project in added {
            self.found.insert(project.clone());
            // A project outside the folders walked is watched too.
            if !self.places.contains_key(Path::new(&project)) {
                self.walk(PathBuf::from(project), Place::top());
            }
        }
    }
}

#[cfg(test)]
mod tests;
