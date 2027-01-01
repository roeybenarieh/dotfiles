use std::io::{BufRead, BufReader, Read, Write};
use std::net::{TcpListener, TcpStream};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;

use super::*;

/// A folder that is removed with the value.
pub(crate) struct TempDir(pub(crate) PathBuf);

impl TempDir {
    pub(crate) fn new() -> Self {
        static NEXT: AtomicUsize = AtomicUsize::new(0);
        let number = NEXT.fetch_add(1, Ordering::Relaxed);
        let path = env::temp_dir().join(format!("autotrust-{}-{number}", process::id()));
        fs::create_dir_all(&path).unwrap();
        Self(path)
    }

    pub(crate) fn write(&self, relative: &str, content: &str) {
        let path = self.0.join(relative);
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(path, content).unwrap();
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

pub(crate) fn set(folders: &[&str]) -> BTreeSet<String> {
    folders.iter().map(|folder| folder.to_string()).collect()
}

#[derive(Default)]
struct Server {
    session: u32,
    waiting: HashSet<String>,
    broken: HashSet<String>,
    approved: Vec<(String, String)>,
}

/// A stand-in for OpenChamber's sign-in and folder trust routes.
struct FakeOpenChamber {
    server: Arc<Mutex<Server>>,
    temp: TempDir,
    url: String,
}

impl FakeOpenChamber {
    fn start() -> Self {
        let server = Arc::new(Mutex::new(Server::default()));
        let temp = TempDir::new();
        temp.write("ui-password", "right-password\n");
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}", listener.local_addr().unwrap());
        let shared = server.clone();
        thread::spawn(move || {
            for stream in listener.incoming() {
                answer(&shared, stream.unwrap());
            }
        });
        Self { server, temp, url }
    }

    fn client(&self) -> Client {
        Client::new(self.url.clone(), self.temp.0.join("ui-password"))
    }

    fn approved(&self) -> Vec<String> {
        let server = self.server.lock().unwrap();
        server
            .approved
            .iter()
            .map(|(folder, _)| folder.clone())
            .collect()
    }
}

fn answer(server: &Mutex<Server>, mut stream: TcpStream) {
    let mut reader = BufReader::new(&stream);
    let mut request = String::new();
    reader.read_line(&mut request).unwrap();
    let mut parts = request.split_whitespace();
    let method = parts.next().unwrap();
    let (path, query) = parts
        .next()
        .map(|target| target.split_once('?').unwrap_or((target, "")))
        .unwrap();

    let (mut cookie, mut length) = (String::new(), 0);
    loop {
        let mut header = String::new();
        reader.read_line(&mut header).unwrap();
        let Some((name, value)) = header.trim_end().split_once(':') else {
            break;
        };
        match name.to_ascii_lowercase().as_str() {
            "cookie" => cookie = value.trim().to_owned(),
            "content-length" => length = value.trim().parse().unwrap(),
            _ => {}
        }
    }
    let mut body = vec![0; length];
    reader.read_exact(&mut body).unwrap();
    let body: Value = serde_json::from_slice(&body).unwrap_or_default();

    let mut server = server.lock().unwrap();
    let mut set_cookie = String::new();
    let (status, reply) = if path == "/auth/session" {
        if body["password"] == "right-password" {
            server.session += 1;
            set_cookie = format!("Set-Cookie: oc_ui_session={}; Path=/\r\n", server.session);
            (200, json!({}))
        } else {
            (401, json!({}))
        }
    } else if cookie != format!("oc_ui_session={}", server.session) {
        (401, json!({}))
    } else if method == "POST" {
        server.approved.push((
            body["directory"].as_str().unwrap().to_owned(),
            body["fingerprint"].as_str().unwrap().to_owned(),
        ));
        (200, json!({}))
    } else {
        let folder = query
            .split('&')
            .find_map(|pair| pair.strip_prefix("directory="))
            .map(percent_decode)
            .unwrap();
        if server.broken.contains(&folder) {
            (500, json!({}))
        } else {
            let assessment = json!({
                "directory": folder,
                "trusted": !server.waiting.contains(&folder),
                "fingerprint": format!("fingerprint of {folder}"),
                "items": [{"kind": "mcp", "name": "nixos"}],
            });
            (200, assessment)
        }
    };
    let reply = reply.to_string();
    write!(
        stream,
        "HTTP/1.1 {status} X\r\nContent-Type: application/json\r\n{set_cookie}Content-Length: {}\r\nConnection: close\r\n\r\n{reply}",
        reply.len()
    )
    .unwrap();
}

/// Decodes a query value the way OpenChamber's server does.
fn percent_decode(value: &str) -> String {
    let mut bytes = value.bytes();
    let mut decoded = Vec::new();
    while let Some(byte) = bytes.next() {
        decoded.push(match byte {
            b'%' => {
                let hex = [bytes.next().unwrap(), bytes.next().unwrap()];
                u8::from_str_radix(std::str::from_utf8(&hex).unwrap(), 16).unwrap()
            }
            b'+' => b' ',
            other => other,
        });
    }
    String::from_utf8(decoded).unwrap()
}

fn run(client: &mut Client, folders: &[&str]) -> Result<(), Error> {
    approve_all(client, &set(folders), &mut HashSet::new())
}

#[test]
fn approves_only_the_folders_that_are_waiting() {
    let fake = FakeOpenChamber::start();
    let folder = "/a b&c+d#e%f";
    fake.server.lock().unwrap().waiting.insert(folder.into());
    assert!(run(&mut fake.client(), &[folder, "/done"]).is_ok());
    assert_eq!(
        fake.server.lock().unwrap().approved,
        [(folder.to_owned(), format!("fingerprint of {folder}"))]
    );
}

#[test]
fn signs_in_once_and_again_after_the_session_ends() {
    let fake = FakeOpenChamber::start();
    fake.server
        .lock()
        .unwrap()
        .waiting
        .extend(["/a".into(), "/c".into()]);
    let mut client = fake.client();
    assert!(run(&mut client, &["/a", "/b"]).is_ok());
    assert_eq!(fake.server.lock().unwrap().session, 1);
    fake.server.lock().unwrap().session = 5;
    assert!(run(&mut client, &["/c"]).is_ok());
    assert_eq!(fake.server.lock().unwrap().session, 6);
    assert_eq!(fake.approved(), ["/a", "/c"]);
}

#[test]
fn a_folder_that_cannot_be_checked_does_not_block_the_others() {
    let fake = FakeOpenChamber::start();
    fake.server.lock().unwrap().broken.insert("/broken".into());
    fake.server.lock().unwrap().waiting.insert("/later".into());
    assert!(run(&mut fake.client(), &["/broken", "/later"]).is_ok());
    assert_eq!(fake.approved(), ["/later"]);
}

#[test]
fn a_rejected_password_stops_the_pass() {
    let fake = FakeOpenChamber::start();
    fake.temp.write("ui-password", "wrong-password");
    assert!(matches!(
        run(&mut fake.client(), &["/a", "/b"]),
        Err(Error::Status(401))
    ));
    assert!(fake.approved().is_empty());
}
