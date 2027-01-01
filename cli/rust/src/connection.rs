use std::ffi::{CStr, OsString};
use std::io::{self, Read, Write};
use std::os::fd::AsRawFd;
use std::os::unix::ffi::OsStringExt;
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use crate::messages::CommandError;
use crate::signature::{self, PeerToken};

const DEFAULT_PROCESS_NAME: &str = "Holeberry";
const DEFAULT_TIMEOUT_MS: u64 = 100_000;
const MAX_REPLY_BYTES: usize = 4 * 1024 * 1024;
const PASSWD_BUFFER_SIZE: usize = 16 * 1024;

pub struct Connection {
    stream: UnixStream,
    peer_token: Option<PeerToken>,
}

impl Connection {
    pub fn open() -> Result<Self, CommandError> {
        let path = socket_path().ok_or(CommandError::NotRunning)?;
        let stream = match UnixStream::connect(&path) {
            Ok(stream) => stream,
            Err(error) => return Err(classify_connect_error(&error)),
        };
        let peer_token = signature::verify_peer(&stream)?;
        stream
            .set_nonblocking(true)
            .map_err(|_| CommandError::BadReply)?;
        Ok(Self { stream, peer_token })
    }

    pub fn exchange(&mut self, line: &str) -> Result<Vec<u8>, CommandError> {
        let deadline = Instant::now() + Duration::from_millis(timeout_ms());
        self.send_request(line.as_bytes(), deadline)?;
        let raw = self.read_reply(deadline)?;
        signature::verify_peer_after_reply(&self.stream, self.peer_token.as_ref())?;
        Ok(raw)
    }

    fn send_request(&mut self, line: &[u8], deadline: Instant) -> Result<(), CommandError> {
        let mut sent = 0;
        while sent < line.len() {
            match self.stream.write(&line[sent..]) {
                Ok(0) => return Err(CommandError::BadReply),
                Ok(count) => sent += count,
                Err(error) if error.kind() == io::ErrorKind::Interrupted => {}
                Err(error) if error.kind() == io::ErrorKind::WouldBlock => {
                    wait_for(&self.stream, libc::POLLOUT, deadline)?;
                }
                Err(_) => return Err(CommandError::BadReply),
            }
        }
        Ok(())
    }

    fn read_reply(&mut self, deadline: Instant) -> Result<Vec<u8>, CommandError> {
        let mut data: Vec<u8> = Vec::new();
        let mut buffer = [0u8; 8192];
        loop {
            if data.len() >= MAX_REPLY_BYTES {
                return Err(CommandError::BadReply);
            }
            wait_for(&self.stream, libc::POLLIN, deadline)?;
            let room = MAX_REPLY_BYTES - data.len();
            let read_size = room.min(buffer.len());
            let start = data.len();
            match self.stream.read(&mut buffer[..read_size]) {
                Ok(0) => return Err(CommandError::BadReply),
                Ok(count) => {
                    data.extend_from_slice(&buffer[..count]);
                    if let Some(offset) = data[start..].iter().position(|&byte| byte == b'\n') {
                        data.truncate(start + offset + 1);
                        return Ok(data);
                    }
                }
                Err(error) if error.kind() == io::ErrorKind::Interrupted => {}
                Err(error) if error.kind() == io::ErrorKind::WouldBlock => {}
                Err(_) => return Err(CommandError::BadReply),
            }
        }
    }
}

fn wait_for(
    stream: &UnixStream,
    events: libc::c_short,
    deadline: Instant,
) -> Result<(), CommandError> {
    loop {
        let remaining = deadline.saturating_duration_since(Instant::now());
        if remaining.is_zero() {
            return Err(CommandError::TimedOut);
        }
        let timeout = match i32::try_from(remaining.as_millis()) {
            Ok(0) => 1,
            Ok(value) => value,
            Err(_) => i32::MAX,
        };
        let mut poll_fd = libc::pollfd {
            fd: stream.as_raw_fd(),
            events,
            revents: 0,
        };
        // SAFETY: poll_fd is a valid single pollfd for the call duration.
        let result = unsafe { libc::poll(&mut poll_fd, 1, timeout) };
        if result > 0 {
            return Ok(());
        }
        if result == 0 {
            if Instant::now() >= deadline {
                return Err(CommandError::TimedOut);
            }
            continue;
        }
        let error = io::Error::last_os_error();
        if error.kind() == io::ErrorKind::Interrupted {
            continue;
        }
        return Err(CommandError::BadReply);
    }
}

fn classify_connect_error(error: &io::Error) -> CommandError {
    match error.raw_os_error() {
        Some(libc::ENOENT) | Some(libc::ECONNREFUSED) => {
            if process_running(&process_name()) {
                CommandError::AccessOff
            } else {
                CommandError::NotRunning
            }
        }
        _ => CommandError::ConnectionRefused,
    }
}

fn socket_path() -> Option<PathBuf> {
    #[cfg(feature = "test-build")]
    if let Some(value) = std::env::var_os("HOLEBERRY_TEST_SOCKET") {
        return Some(PathBuf::from(value));
    }
    let home = home_directory(std::env::var_os("HOME"))?;
    Some(default_socket_path(&home))
}

fn default_socket_path(home: &Path) -> PathBuf {
    let file_name = if cfg!(feature = "test-build") {
        "agent-debug.sock"
    } else {
        "agent.sock"
    };
    home.join("Library")
        .join("Application Support")
        .join("Holeberry")
        .join(file_name)
}

fn home_directory(home: Option<OsString>) -> Option<PathBuf> {
    if let Some(home) = home
        && !home.is_empty()
    {
        return Some(PathBuf::from(home));
    }
    passwd_home()
}

fn passwd_home() -> Option<PathBuf> {
    // SAFETY: getuid takes no arguments and has no preconditions.
    let uid = unsafe { libc::getuid() };
    let mut buffer = vec![0u8; PASSWD_BUFFER_SIZE];
    // SAFETY: an all-zero passwd is a valid starting value for getpwuid_r.
    let mut passwd: libc::passwd = unsafe { std::mem::zeroed() };
    let mut result: *mut libc::passwd = std::ptr::null_mut();
    // SAFETY: all pointers are valid for the call; buffer and passwd are live.
    let status = unsafe {
        libc::getpwuid_r(
            uid,
            &mut passwd,
            buffer.as_mut_ptr().cast(),
            buffer.len(),
            &mut result,
        )
    };
    if status != 0 || result.is_null() || passwd.pw_dir.is_null() {
        return None;
    }
    // SAFETY: getpwuid_r succeeded and pw_dir is a NUL-terminated string.
    let bytes = unsafe { CStr::from_ptr(passwd.pw_dir) }.to_bytes();
    if bytes.is_empty() {
        return None;
    }
    Some(PathBuf::from(OsString::from_vec(bytes.to_vec())))
}

fn process_name() -> String {
    #[cfg(feature = "test-build")]
    if let Ok(name) = std::env::var("HOLEBERRY_TEST_PROCESS") {
        return name;
    }
    DEFAULT_PROCESS_NAME.to_string()
}

fn timeout_ms() -> u64 {
    #[cfg(feature = "test-build")]
    if let Some(value) = std::env::var("HOLEBERRY_TEST_TIMEOUT_MS")
        .ok()
        .and_then(|text| text.parse::<u64>().ok())
    {
        return value;
    }
    DEFAULT_TIMEOUT_MS
}

fn process_running(name: &str) -> bool {
    if name.is_empty() {
        return false;
    }
    // SAFETY: a null buffer with zero size requests the process count.
    let estimated = unsafe { libc::proc_listallpids(std::ptr::null_mut(), 0) };
    if estimated <= 0 {
        return false;
    }
    let capacity = match usize::try_from(estimated) {
        Ok(value) => value.saturating_add(64),
        Err(_) => return false,
    };
    let mut pids = vec![0 as libc::pid_t; capacity];
    let byte_size = match i32::try_from(
        pids.len()
            .saturating_mul(std::mem::size_of::<libc::pid_t>()),
    ) {
        Ok(value) => value,
        Err(_) => return false,
    };
    // SAFETY: pids is writable for byte_size bytes.
    let count = unsafe { libc::proc_listallpids(pids.as_mut_ptr().cast(), byte_size) };
    if count <= 0 {
        return false;
    }
    let count = match usize::try_from(count) {
        Ok(value) => value,
        Err(_) => return false,
    };
    // SAFETY: getuid takes no arguments and has no preconditions.
    let own_uid = unsafe { libc::getuid() };
    for &pid in pids.iter().take(count) {
        if pid <= 0 {
            continue;
        }
        // SAFETY: proc_bsdinfo is plain data; all zero bytes are a valid value.
        let mut info: libc::proc_bsdinfo = unsafe { std::mem::zeroed() };
        let info_size = std::mem::size_of::<libc::proc_bsdinfo>() as libc::c_int;
        // SAFETY: info is writable for info_size bytes and matches the flavor.
        let result = unsafe {
            libc::proc_pidinfo(
                pid,
                libc::PROC_PIDTBSDINFO,
                0,
                (&mut info as *mut libc::proc_bsdinfo).cast(),
                info_size,
            )
        };
        if result <= 0 || info.pbi_uid != own_uid {
            continue;
        }
        if info
            .pbi_name
            .iter()
            .map(|&byte| byte as u8)
            .take_while(|&byte| byte != 0)
            .eq(name.bytes())
        {
            return true;
        }
    }
    false
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn passwd_home_matches_current_user_home() {
        let from_passwd = passwd_home().expect("home directory from the user database");
        let from_home = std::env::var_os("HOME")
            .map(PathBuf::from)
            .expect("HOME environment variable");
        assert_eq!(from_passwd, from_home);
    }

    #[test]
    fn home_directory_uses_passwd_home_without_value() {
        assert_eq!(home_directory(None), passwd_home());
    }

    #[test]
    fn home_directory_uses_passwd_home_for_empty_value() {
        assert_eq!(home_directory(Some(OsString::new())), passwd_home());
    }

    #[test]
    fn home_directory_uses_given_value() {
        assert_eq!(
            home_directory(Some(OsString::from("/Users/example"))),
            Some(PathBuf::from("/Users/example"))
        );
    }

    #[cfg(not(feature = "test-build"))]
    #[test]
    fn release_build_uses_the_release_socket() {
        assert_eq!(
            default_socket_path(Path::new("/Users/example")),
            PathBuf::from("/Users/example/Library/Application Support/Holeberry/agent.sock")
        );
    }

    #[cfg(feature = "test-build")]
    #[test]
    fn test_build_uses_the_debug_socket() {
        assert_eq!(
            default_socket_path(Path::new("/Users/example")),
            PathBuf::from("/Users/example/Library/Application Support/Holeberry/agent-debug.sock")
        );
    }
}
