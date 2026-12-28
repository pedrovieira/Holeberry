use std::ffi::c_void;
use std::os::fd::AsRawFd;
use std::os::unix::net::UnixStream;
use std::ptr;

use core_foundation::base::TCFType;
use core_foundation::data::CFData;
use core_foundation::dictionary::{CFDictionary, CFDictionaryRef};
use core_foundation::string::{CFString, CFStringRef};
use security_framework::os::macos::code_signing::{
    Flags, GuestAttributes, SecCode, SecRequirement,
};

use crate::messages::CommandError;

const SOL_LOCAL: libc::c_int = 0;
const LOCAL_PEERTOKEN: libc::c_int = 6;
const AUDIT_TOKEN_SIZE: usize = 32;
pub type PeerToken = [u8; AUDIT_TOKEN_SIZE];
const SIGNING_INFORMATION: u32 = 1 << 1;
const APP_IDENTIFIER: &str = "me.pedrovieira.holeberry";

unsafe extern "C" {
    static kSecCodeInfoTeamIdentifier: CFStringRef;
    fn SecCodeCopySigningInformation(
        code: *const c_void,
        flags: u32,
        information: *mut CFDictionaryRef,
    ) -> i32;
}

pub fn verify_peer(stream: &UnixStream) -> Result<Option<PeerToken>, CommandError> {
    if cfg!(feature = "test-build") {
        return Ok(None);
    }
    verify_peer_release(stream)
        .map(Some)
        .ok_or(CommandError::UntrustedApp)
}

fn verify_peer_release(stream: &UnixStream) -> Option<PeerToken> {
    let fd = stream.as_raw_fd();
    if !peer_is_same_user(fd) {
        return None;
    }
    let token = peer_audit_token(fd)?;
    let team = own_team_identifier()?;
    if check_guest(&token, &team) {
        Some(token)
    } else {
        None
    }
}

pub fn verify_peer_after_reply(
    stream: &UnixStream,
    expected: Option<&PeerToken>,
) -> Result<(), CommandError> {
    if cfg!(feature = "test-build") {
        return Ok(());
    }
    let expected = expected.ok_or(CommandError::UntrustedReply)?;
    match peer_audit_token(stream.as_raw_fd()) {
        Some(token) if token == *expected => Ok(()),
        _ => Err(CommandError::UntrustedReply),
    }
}

fn peer_is_same_user(fd: i32) -> bool {
    let mut uid: libc::uid_t = 0;
    let mut gid: libc::gid_t = 0;
    // SAFETY: fd is an open socket and uid and gid are valid out pointers.
    let status = unsafe { libc::getpeereid(fd, &mut uid, &mut gid) };
    if status != 0 {
        return false;
    }
    // SAFETY: getuid takes no arguments and has no preconditions.
    uid == unsafe { libc::getuid() }
}

fn peer_audit_token(fd: i32) -> Option<PeerToken> {
    let mut token = [0u8; AUDIT_TOKEN_SIZE];
    let mut length = AUDIT_TOKEN_SIZE as libc::socklen_t;
    // SAFETY: fd is open, the token buffer is writable, and length is valid.
    let result = unsafe {
        libc::getsockopt(
            fd,
            SOL_LOCAL,
            LOCAL_PEERTOKEN,
            token.as_mut_ptr().cast::<c_void>(),
            &mut length,
        )
    };
    if result != 0 || usize::try_from(length).ok() != Some(AUDIT_TOKEN_SIZE) {
        return None;
    }
    Some(token)
}

fn own_team_identifier() -> Option<String> {
    let code = SecCode::for_self(Flags::NONE).ok()?;
    let mut info_ptr: CFDictionaryRef = ptr::null();
    // SAFETY: info_ptr is a valid out pointer and code is a live SecCodeRef.
    let status = unsafe {
        SecCodeCopySigningInformation(code.as_CFTypeRef(), SIGNING_INFORMATION, &mut info_ptr)
    };
    if status != 0 || info_ptr.is_null() {
        return None;
    }
    // SAFETY: the call succeeded and returned a new CFDictionary.
    let info =
        unsafe { CFDictionary::<*const c_void, *const c_void>::wrap_under_create_rule(info_ptr) };
    // SAFETY: kSecCodeInfoTeamIdentifier is a constant CFString owned by Security.
    let key = unsafe { CFString::wrap_under_get_rule(kSecCodeInfoTeamIdentifier) };
    let value_ptr = *info.find(key.as_CFTypeRef())?;
    // SAFETY: value_ptr is an object in the live dictionary; the get rule retains it.
    let value_type = unsafe { core_foundation::base::CFType::wrap_under_get_rule(value_ptr) };
    let value = value_type.downcast::<CFString>()?;
    let team = value.to_string();
    if team.is_empty()
        || !team
            .chars()
            .all(|character| character.is_ascii_alphanumeric())
    {
        return None;
    }
    Some(team)
}

fn check_guest(token: &PeerToken, team: &str) -> bool {
    let token_data = CFData::from_buffer(token);
    let mut attributes = GuestAttributes::new();
    attributes.set_audit_token(token_data.as_concrete_TypeRef());
    let guest = match SecCode::copy_guest_with_attribues(None, &attributes, Flags::NONE) {
        Ok(guest) => guest,
        Err(_) => return false,
    };
    let requirement_text = format!(
        "anchor apple generic and identifier \"{APP_IDENTIFIER}\" and certificate leaf[subject.OU] = \"{team}\""
    );
    let requirement = match requirement_text.parse::<SecRequirement>() {
        Ok(requirement) => requirement,
        Err(_) => return false,
    };
    guest.check_validity(Flags::NONE, &requirement).is_ok()
}
