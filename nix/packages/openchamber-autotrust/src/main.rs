//! Approve OpenChamber's folder trust prompts (extra.openchamber.autoTrust).
//!
//! OpenChamber pauses a folder whose OpenCode configuration would run something
//! until the user trusts it. This gives that answer, through the same API as the
//! "Trust and open" button, as soon as such a folder appears or changes.

mod watch;

use std::collections::{BTreeSet, HashSet};
use std::path::PathBuf;
use std::sync::mpsc::RecvTimeoutError;
use std::time::{Duration, Instant};
use std::{env, fs, process};

use serde::Deserialize;
use serde_json::{json, Value};
use ureq::http::Response;
use ureq::{Agent, Body};

use watch::Watcher;

/// How often everything is checked again, for changes the watches cannot see,
/// such as to a plugin file outside `.opencode`.
const SWEEP_INTERVAL: Duration = Duration::from_secs(300);
/// How long changes are collected, such as those of a clone, before checking.
const SETTLE: Duration = Duration::from_millis(200);
/// The first wait when OpenChamber cannot be used, doubled each time after.
const RETRY_INTERVAL: Duration = Duration::from_secs(1);
/// Longer than OpenChamber's 5 minute window for counting failed sign-ins.
const REJECTED_INTERVAL: Duration = Duration::from_secs(600);
const TRUST_ROUTE: &str = "/api/opencode/trust";

#[derive(Debug)]
enum Error {
    /// OpenChamber answered with this HTTP status.
    Status(u16),
    Other(String),
}

impl From<ureq::Error> for Error {
    fn from(error: ureq::Error) -> Self {
        Self::Other(error.to_string())
    }
}

impl From<std::io::Error> for Error {
    fn from(error: std::io::Error) -> Self {
        Self::Other(error.to_string())
    }
}

/// The local OpenChamber API, signed in with its UI password.
struct Client {
    url: String,
    password_file: PathBuf,
    agent: Agent,
    cookie: String,
}

impl Client {
    fn new(url: String, password_file: PathBuf) -> Self {
        let config = Agent::config_builder()
            .proxy(None)
            .http_status_as_error(false)
            .timeout_global(Some(Duration::from_secs(30)))
            .build();
        Self {
            url,
            password_file,
            agent: config.into(),
            cookie: String::new(),
        }
    }

    /// GETs `route`, or POSTs `body` to it.
    fn send(
        &self,
        route: &str,
        query: &[(&str, &str)],
        body: Option<&Value>,
    ) -> Result<Response<Body>, Error> {
        let url = format!("{}{route}", self.url);
        let response = match body {
            Some(body) => self
                .agent
                .post(&url)
                .query_pairs(query.iter().copied())
                .header("Cookie", &self.cookie)
                .send_json(body)?,
            None => self
                .agent
                .get(&url)
                .query_pairs(query.iter().copied())
                .header("Cookie", &self.cookie)
                .call()?,
        };
        let status = response.status();
        if status.is_success() {
            Ok(response)
        } else {
            Err(Error::Status(status.as_u16()))
        }
    }

    /// Like `send`, signing in first when the session is missing or over.
    fn call(
        &mut self,
        route: &str,
        query: &[(&str, &str)],
        body: Option<&Value>,
    ) -> Result<Response<Body>, Error> {
        match self.send(route, query, body) {
            Err(Error::Status(401)) => {
                self.sign_in()?;
                self.send(route, query, body)
            }
            result => result,
        }
    }

    fn sign_in(&mut self) -> Result<(), Error> {
        let password = fs::read_to_string(&self.password_file)?;
        let body = json!({ "password": password.trim() });
        let response = self.send("/auth/session", &[], Some(&body))?;
        self.cookie = response
            .headers()
            .get_all("set-cookie")
            .iter()
            .filter_map(|cookie| cookie.to_str().ok()?.split(';').next())
            .collect::<Vec<_>>()
            .join("; ");
        Ok(())
    }
}

#[derive(Deserialize)]
struct Assessment {
    directory: String,
    trusted: bool,
    fingerprint: Option<String>,
    items: Vec<Item>,
}

#[derive(Deserialize)]
struct Item {
    kind: String,
    name: String,
}

/// Trusts `folder` if it is waiting, returning what that approved.
fn approve(client: &mut Client, folder: &str) -> Result<Option<String>, Error> {
    // activation also covers connecting a server the configuration disables.
    let query = [("directory", folder), ("activation", "true")];
    let state: Assessment = client
        .call(TRUST_ROUTE, &query, None)?
        .body_mut()
        .read_json()?;
    if state.trusted {
        return Ok(None);
    }
    let answer = json!({ "directory": state.directory, "fingerprint": state.fingerprint });
    client.call(TRUST_ROUTE, &query, Some(&answer))?;
    let approved: Vec<String> = state
        .items
        .iter()
        .map(|item| format!("{} {}", item.kind, item.name).trim().to_owned())
        .collect();
    Ok(Some(approved.join(", ")))
}

fn approve_all(
    client: &mut Client,
    folders: &BTreeSet<String>,
    reported: &mut HashSet<(String, u16)>,
) -> Result<(), Error> {
    for folder in folders {
        match approve(client, folder) {
            Ok(Some(approved)) => println!("Trusted {folder}: {approved}"),
            Ok(None) => {}
            // A problem with this folder only; the others can still be checked.
            Err(Error::Status(status)) if !matches!(status, 401 | 403 | 429) => {
                if reported.insert((folder.clone(), status)) {
                    println!("Skipped {folder}: HTTP {status}");
                }
            }
            Err(error) => return Err(error),
        }
    }
    Ok(())
}

fn main() {
    let mut args = env::args().skip(1);
    let (Some(data_dir), Some(port), Some(home)) = (args.next(), args.next(), env::var_os("HOME"))
    else {
        eprintln!("usage: openchamber-autotrust <data-dir> <port>, with HOME set");
        process::exit(2);
    };
    let data_dir = PathBuf::from(data_dir);
    let mut client = Client::new(
        format!("http://127.0.0.1:{port}"),
        data_dir.join("ui-password"),
    );
    let (mut watcher, events) = match Watcher::new(PathBuf::from(home), data_dir) {
        Ok(watching) => watching,
        Err(error) => {
            eprintln!("Cannot watch for changes: {error}");
            process::exit(1);
        }
    };

    let mut reported = HashSet::new();
    let mut pending = watcher.rescan();
    let mut next_sweep = Instant::now() + SWEEP_INTERVAL;
    // Nothing is asked before `retry_at`, set when OpenChamber cannot be used.
    let mut retry_at = Instant::now();
    let mut retry_after = RETRY_INTERVAL;
    loop {
        if !pending.is_empty() && Instant::now() >= retry_at {
            match approve_all(&mut client, &pending, &mut reported) {
                Ok(()) => {
                    pending.clear();
                    retry_after = RETRY_INTERVAL;
                }
                Err(Error::Status(status)) => {
                    retry_at = Instant::now() + REJECTED_INTERVAL;
                    let seconds = REJECTED_INTERVAL.as_secs();
                    eprintln!(
                        "OpenChamber refused the request (HTTP {status}); retrying in {seconds}s"
                    );
                }
                Err(Error::Other(error)) => {
                    retry_at = Instant::now() + retry_after;
                    retry_after = SWEEP_INTERVAL.min(retry_after * 2);
                    eprintln!("Cannot use OpenChamber: {error}");
                }
            }
        }

        // Sleeps until a file changes, unless something is still to be done.
        let wake = if pending.is_empty() {
            next_sweep
        } else {
            next_sweep.min(retry_at)
        };
        match events.recv_timeout(wake.saturating_duration_since(Instant::now())) {
            Ok(event) => {
                watcher.note(event);
                let settled = Instant::now() + SETTLE;
                while let Ok(event) =
                    events.recv_timeout(settled.saturating_duration_since(Instant::now()))
                {
                    watcher.note(event);
                }
                pending.extend(watcher.take_changed());
            }
            Err(RecvTimeoutError::Timeout) => {}
            Err(RecvTimeoutError::Disconnected) => process::exit(1),
        }
        if Instant::now() >= next_sweep {
            pending.extend(watcher.rescan());
            next_sweep = Instant::now() + SWEEP_INTERVAL;
        }
    }
}

#[cfg(test)]
mod tests;
