use std::marker::PhantomData;

use serde::de::DeserializeOwned;
use serde::{Deserialize, Serialize};

use crate::arguments::{Command, GravityAction};

pub const MAX_REQUEST_LINE_BYTES: usize = 65_536;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CommandError {
    NotRunning,
    AccessOff,
    ConnectionRefused,
    UntrustedApp,
    UntrustedReply,
    VersionMismatch,
    TimedOut,
    BadReply,
}

impl CommandError {
    pub fn code(self) -> &'static str {
        match self {
            CommandError::NotRunning => "notRunning",
            CommandError::AccessOff => "accessOff",
            CommandError::ConnectionRefused => "connectionRefused",
            CommandError::UntrustedApp => "untrustedApp",
            CommandError::UntrustedReply => "untrustedReply",
            CommandError::VersionMismatch => "versionMismatch",
            CommandError::TimedOut => "timedOut",
            CommandError::BadReply => "badReply",
        }
    }

    pub fn text(self) -> &'static str {
        match self {
            CommandError::NotRunning => "Holeberry is not running. Open it with: open -a Holeberry",
            CommandError::AccessOff => {
                "Agent access is off. Turn it on in Holeberry Settings > AI."
            }
            CommandError::ConnectionRefused => {
                "The system refused the connection. The agent's sandbox may block it."
            }
            CommandError::UntrustedApp => {
                "The program that answered is not Holeberry. Nothing was sent."
            }
            CommandError::UntrustedReply => {
                "The reply did not come from Holeberry. The result is unknown."
            }
            CommandError::VersionMismatch => {
                "Holeberry and this command are different versions. Restart Holeberry."
            }
            CommandError::TimedOut => "Holeberry did not reply in time.",
            CommandError::BadReply => "Holeberry sent a reply that this command cannot read.",
        }
    }

    pub fn exit_code(self) -> i32 {
        match self {
            CommandError::AccessOff => 4,
            CommandError::NotRunning
            | CommandError::ConnectionRefused
            | CommandError::UntrustedApp
            | CommandError::UntrustedReply
            | CommandError::VersionMismatch => 3,
            CommandError::TimedOut | CommandError::BadReply => 1,
        }
    }
}

#[derive(Serialize)]
struct Request<'a> {
    version: u32,
    command: &'a str,
    #[serde(rename = "serverID", skip_serializing_if = "Option::is_none")]
    server_id: Option<&'a str>,
    #[serde(skip_serializing_if = "Option::is_none")]
    limit: Option<u32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    seconds: Option<u32>,
    #[serde(rename = "noEnd", skip_serializing_if = "Option::is_none")]
    no_end: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    domain: Option<&'a str>,
}

pub fn request_line(command: &Command) -> String {
    let mut request = Request {
        version: 1,
        command: "",
        server_id: None,
        limit: None,
        seconds: None,
        no_end: None,
        domain: None,
    };
    match command {
        Command::Servers(_) => {
            request.command = "servers";
        }
        Command::Status(args) => {
            request.command = "status";
            request.server_id = args.server.as_deref();
        }
        Command::Stats(args) => {
            request.command = "stats";
            request.server_id = args.server.as_deref();
        }
        Command::Blocked(args) => {
            request.command = "blocked";
            request.server_id = args.common.server.as_deref();
            request.limit = Some(args.limit);
        }
        Command::Clients(args) => {
            request.command = "clients";
            request.server_id = args.server.as_deref();
        }
        Command::Pause(args) => {
            request.command = "pause";
            request.server_id = args.common.server.as_deref();
            set_end(&mut request, args.end.duration);
        }
        Command::Resume(args) => {
            request.command = "resume";
            request.server_id = args.server.as_deref();
        }
        Command::Unblock(args) => {
            request.command = "unblock";
            request.server_id = args.common.server.as_deref();
            request.domain = Some(args.domain.as_str());
            set_end(&mut request, args.end.duration);
        }
        Command::Gravity(args) => {
            let GravityAction::Update(update) = &args.action;
            request.command = "updateGravity";
            request.server_id = update.server.as_deref();
        }
    }
    let mut line = serde_json::to_string(&request).expect("request serialization cannot fail");
    line.push('\n');
    line
}

fn set_end(request: &mut Request<'_>, duration: Option<u32>) {
    match duration {
        Some(seconds) => request.seconds = Some(seconds),
        None => request.no_end = Some(true),
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum StatusState {
    Active,
    Paused,
    PausedNoEnd,
    PausedUnknownEnd,
    Partial,
}

#[derive(Debug, Clone, Deserialize)]
pub struct PausedEntry {
    pub server: String,
    #[serde(rename = "serverID")]
    _server_id: String,
    #[serde(rename = "remainingSeconds")]
    pub remaining_seconds: Option<u64>,
    #[serde(rename = "noEnd")]
    pub no_end: bool,
}

trait JsonShape {
    fn matches(value: &serde_json::Value) -> bool;
}

struct ObjectShape;

impl JsonShape for ObjectShape {
    fn matches(value: &serde_json::Value) -> bool {
        value.is_object()
    }
}

struct StringShape;

impl JsonShape for StringShape {
    fn matches(value: &serde_json::Value) -> bool {
        value.is_string()
    }
}

struct Strict<T, S>(T, PhantomData<S>);

impl<T, S> Strict<T, S> {
    fn into_inner(self) -> T {
        self.0
    }
}

impl<'de, T, S> Deserialize<'de> for Strict<T, S>
where
    T: DeserializeOwned,
    S: JsonShape,
{
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        let value = serde_json::Value::deserialize(deserializer)?;
        if !S::matches(&value) {
            return Err(serde::de::Error::custom("wrong JSON type"));
        }
        let inner = serde_json::from_value(value).map_err(serde::de::Error::custom)?;
        Ok(Strict(inner, PhantomData))
    }
}

type JsonObject<T> = Strict<T, ObjectShape>;
type JsonString<T> = Strict<T, StringShape>;

#[derive(Debug, Clone)]
pub struct StatusReply {
    pub state: StatusState,
    pub remaining_seconds: Option<u64>,
    pub paused: Vec<PausedEntry>,
}

#[derive(Deserialize)]
struct StatusReplyWire {
    state: JsonString<StatusState>,
    #[serde(rename = "remainingSeconds")]
    remaining_seconds: Option<u64>,
    paused: Vec<JsonObject<PausedEntry>>,
}

#[derive(Debug, Clone, Deserialize)]
pub struct ServerRow {
    pub id: String,
    pub label: String,
    #[serde(rename = "type")]
    pub server_type: String,
    pub url: String,
    #[serde(rename = "canUpdateGravity")]
    _can_update_gravity: bool,
    #[serde(rename = "canUnblockDomains")]
    _can_unblock_domains: bool,
}

#[derive(Debug, Clone, Deserialize)]
pub struct StatsReply {
    pub window: String,
    pub queries: u64,
    pub blocked: u64,
    #[serde(rename = "blockedPercentage")]
    pub blocked_percentage: f64,
    #[serde(rename = "gravityLastUpdated")]
    pub gravity_last_updated: Option<String>,
}

#[derive(Debug, Clone, Deserialize)]
pub struct BlockedRow {
    pub domain: String,
    #[serde(rename = "lastBlocked")]
    pub last_blocked: String,
    #[serde(rename = "lastDevice")]
    pub last_device: String,
    pub count: u64,
}

#[derive(Debug, Clone)]
pub struct BlockedReply {
    _window: String,
    pub blocked: Vec<BlockedRow>,
}

#[derive(Deserialize)]
struct BlockedReplyWire {
    #[serde(rename = "window")]
    window: String,
    blocked: Vec<JsonObject<BlockedRow>>,
}

#[derive(Debug, Clone, Deserialize)]
pub struct ClientRow {
    pub name: Option<String>,
    pub ip: String,
    pub queries: u64,
    pub blocked: u64,
    pub server: Option<String>,
}

#[derive(Debug, Clone)]
pub struct ClientsReply {
    pub window: String,
    pub clients: Vec<ClientRow>,
}

#[derive(Deserialize)]
struct ClientsReplyWire {
    window: String,
    clients: Vec<JsonObject<ClientRow>>,
}

#[derive(Deserialize)]
struct ServersReply {
    servers: Vec<JsonObject<ServerRow>>,
}

#[derive(Deserialize)]
struct ActionReply {
    message: String,
}

#[derive(Debug, Clone)]
pub enum ReplyOk {
    Servers(Vec<ServerRow>),
    Status(StatusReply),
    Stats(StatsReply),
    Blocked(BlockedReply),
    Clients(ClientsReply),
    Action(String),
}

#[derive(Debug, Clone)]
pub enum Reply {
    Success {
        complete: bool,
        problems: Vec<String>,
        data: ReplyOk,
    },
    Failure {
        code: String,
        message: String,
    },
}

pub fn exit_code_for_reply(reply: &Reply) -> i32 {
    match reply {
        Reply::Success { complete, .. } => {
            if *complete {
                0
            } else {
                2
            }
        }
        Reply::Failure { code, .. } => exit_code_for_error_code(code),
    }
}

fn exit_code_for_error_code(code: &str) -> i32 {
    match code {
        "accessOff" | "actionNotAllowed" => 4,
        "declined" => 5,
        "versionMismatch" => 3,
        _ => 1,
    }
}

#[derive(Deserialize)]
struct VersionField {
    version: serde_json::Number,
}

#[derive(Deserialize)]
struct OkField {
    ok: bool,
}

#[derive(Deserialize)]
struct ErrorReply {
    error: JsonObject<ErrorDetail>,
}

#[derive(Deserialize)]
struct ErrorDetail {
    code: String,
    message: String,
}

#[derive(Deserialize)]
struct Problem {
    #[serde(rename = "server")]
    _server: String,
    #[serde(rename = "serverID")]
    _server_id: String,
    message: String,
    #[serde(rename = "skipped")]
    _skipped: bool,
}

#[derive(Deserialize)]
struct Success<D> {
    complete: bool,
    problems: Vec<JsonObject<Problem>>,
    #[serde(flatten)]
    data: D,
}

fn parse_success<D: DeserializeOwned>(text: &str) -> Result<(bool, Vec<String>, D), CommandError> {
    let reply: Success<D> = serde_json::from_str(text).map_err(|_| CommandError::BadReply)?;
    let problems = reply
        .problems
        .into_iter()
        .map(|problem| problem.into_inner().message)
        .collect();
    Ok((reply.complete, problems, reply.data))
}

pub fn parse_reply(raw: &[u8], command: &Command) -> Result<Reply, CommandError> {
    let text = std::str::from_utf8(raw).map_err(|_| CommandError::BadReply)?;
    if !text.trim_start().starts_with('{') {
        return Err(CommandError::BadReply);
    }
    let version: VersionField = serde_json::from_str(text).map_err(|_| CommandError::BadReply)?;
    if !(version.version.is_i64() || version.version.is_u64()) {
        return Err(CommandError::BadReply);
    }
    if version.version.as_i64() != Some(1) && version.version.as_u64() != Some(1) {
        return Err(CommandError::VersionMismatch);
    }
    let head: OkField = serde_json::from_str(text).map_err(|_| CommandError::BadReply)?;
    if !head.ok {
        let failure: ErrorReply = serde_json::from_str(text).map_err(|_| CommandError::BadReply)?;
        let error = failure.error.into_inner();
        return Ok(Reply::Failure {
            code: error.code,
            message: error.message,
        });
    }
    let (complete, problems, data) = match command {
        Command::Servers(_) => {
            let (complete, problems, data) = parse_success::<ServersReply>(text)?;
            let servers = data.servers.into_iter().map(Strict::into_inner).collect();
            (complete, problems, ReplyOk::Servers(servers))
        }
        Command::Status(_) => {
            let (complete, problems, data) = parse_success::<StatusReplyWire>(text)?;
            let status = StatusReply {
                state: data.state.into_inner(),
                remaining_seconds: data.remaining_seconds,
                paused: data.paused.into_iter().map(Strict::into_inner).collect(),
            };
            (complete, problems, ReplyOk::Status(status))
        }
        Command::Stats(_) => {
            let (complete, problems, data) = parse_success::<StatsReply>(text)?;
            (complete, problems, ReplyOk::Stats(data))
        }
        Command::Blocked(_) => {
            let (complete, problems, data) = parse_success::<BlockedReplyWire>(text)?;
            let blocked = BlockedReply {
                _window: data.window,
                blocked: data.blocked.into_iter().map(Strict::into_inner).collect(),
            };
            (complete, problems, ReplyOk::Blocked(blocked))
        }
        Command::Clients(_) => {
            let (complete, problems, data) = parse_success::<ClientsReplyWire>(text)?;
            let clients = ClientsReply {
                window: data.window,
                clients: data.clients.into_iter().map(Strict::into_inner).collect(),
            };
            (complete, problems, ReplyOk::Clients(clients))
        }
        Command::Pause(_) | Command::Resume(_) | Command::Unblock(_) | Command::Gravity(_) => {
            let (complete, problems, data) = parse_success::<ActionReply>(text)?;
            (complete, problems, ReplyOk::Action(data.message))
        }
    };
    Ok(Reply::Success {
        complete,
        problems,
        data,
    })
}
