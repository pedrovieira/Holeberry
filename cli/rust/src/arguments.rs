use std::fmt;
use std::io::Write;

use clap::{Args, CommandFactory, Parser, Subcommand};

use crate::durations::parse_duration;

const ABOUT: &str = "Ask the running Holeberry app for information or for an action.";
const LONG_ABOUT: &str = "Ask the running Holeberry app for information or for an action.

Holeberry treats all your Pi-hole servers as one. Run commands without --server unless the user asks about one specific server.

Agents can see server addresses, blocked domains and device names.";

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct UuidError;

impl fmt::Display for UuidError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("invalid UUID")
    }
}

impl std::error::Error for UuidError {}

#[derive(Parser)]
#[command(name = "holeberry", version = crate::VERSION, about = ABOUT, long_about = LONG_ABOUT)]
pub struct Cli {
    #[command(subcommand)]
    pub command: Command,
}

#[derive(Subcommand)]
pub enum Command {
    /// List your Pi-hole servers and their IDs
    Servers(ServersArgs),
    /// Show whether blocking is active
    Status(ServerArgs),
    /// Show query totals for about the last 24 hours
    Stats(ServerArgs),
    /// Show the domains blocked in the last hour
    Blocked(BlockedArgs),
    /// Show query counts for each device, for about the last 24 hours
    Clients(ServerArgs),
    /// Pause all blocking
    #[command(
        override_usage = "holeberry pause --for <DURATION> [OPTIONS]\n       holeberry pause --indefinitely [OPTIONS]"
    )]
    Pause(PauseArgs),
    /// Resume blocking
    Resume(ServerArgs),
    /// Allow one domain
    #[command(
        override_usage = "holeberry unblock <DOMAIN> --for <DURATION> [OPTIONS]\n       holeberry unblock <DOMAIN> --permanently [OPTIONS]"
    )]
    Unblock(UnblockArgs),
    /// Manage Gravity, the blocklists of Pi-hole
    Gravity(GravityArgs),
}

impl Command {
    pub fn json(&self) -> bool {
        match self {
            Self::Servers(args) => args.json,
            Self::Status(args) | Self::Stats(args) | Self::Clients(args) | Self::Resume(args) => {
                args.json
            }
            Self::Blocked(args) => args.common.json,
            Self::Pause(args) => args.common.json,
            Self::Unblock(args) => args.common.json,
            Self::Gravity(args) => {
                let GravityAction::Update(args) = &args.action;
                args.json
            }
        }
    }
}

#[derive(Args)]
pub struct ServersArgs {
    /// Print the result as JSON
    #[arg(long)]
    pub json: bool,
}

#[derive(Args)]
pub struct ServerArgs {
    /// Use one server only, by its ID from "holeberry servers"
    #[arg(long = "server", value_name = "ID", value_parser = parse_uuid)]
    pub server: Option<String>,
    /// Print the result as JSON
    #[arg(long)]
    pub json: bool,
}

#[derive(Args)]
pub struct BlockedArgs {
    #[command(flatten)]
    pub common: ServerArgs,
    /// Number of domains, from 1 to 100
    #[arg(long, default_value_t = 20, value_parser = clap::value_parser!(u32).range(1..=100))]
    pub limit: u32,
}

#[derive(Args)]
pub struct PauseArgs {
    #[command(flatten)]
    pub common: ServerArgs,
    #[command(flatten)]
    pub end: PauseEndArgs,
}

// Not required in clap: clap would print the group as <--for <DURATION>|--indefinitely>.
#[derive(Args)]
#[group(multiple = false)]
pub struct PauseEndArgs {
    /// How long, such as 30s, 20m or 1h30m, up to 24h
    #[arg(long = "for", value_name = "DURATION", value_parser = parse_duration)]
    pub duration: Option<u32>,
    /// No end time
    #[arg(long)]
    pub indefinitely: bool,
}

#[derive(Args)]
pub struct UnblockArgs {
    /// Exact domain name, such as example.com
    #[arg(value_name = "DOMAIN")]
    pub domain: String,
    #[command(flatten)]
    pub common: ServerArgs,
    #[command(flatten)]
    pub end: UnblockEndArgs,
}

// Not required in clap: clap would print the group as <--for <DURATION>|--permanently>.
#[derive(Args)]
#[group(multiple = false)]
pub struct UnblockEndArgs {
    /// How long, such as 30s, 20m or 1h30m, up to 24h
    #[arg(long = "for", value_name = "DURATION", value_parser = parse_duration)]
    pub duration: Option<u32>,
    /// No end time
    #[arg(long)]
    pub permanently: bool,
}

#[derive(Args)]
pub struct GravityArgs {
    #[command(subcommand)]
    pub action: GravityAction,
}

#[derive(Subcommand)]
pub enum GravityAction {
    /// Start a Gravity update, which can take 15 minutes
    Update(ServerArgs),
}

fn parse_uuid(text: &str) -> Result<String, UuidError> {
    let bytes = text.as_bytes();
    if bytes.len() != 36 {
        return Err(UuidError);
    }
    for (index, byte) in bytes.iter().enumerate() {
        if matches!(index, 8 | 13 | 18 | 23) {
            if *byte != b'-' {
                return Err(UuidError);
            }
        } else if !byte.is_ascii_hexdigit() {
            return Err(UuidError);
        }
    }
    Ok(text.to_string())
}

fn write_exit(stderr: bool, text: &str, code: i32) -> ! {
    if stderr {
        let mut handle = std::io::stderr().lock();
        let _ = handle.write_all(text.as_bytes());
        let _ = handle.flush();
    } else {
        let mut handle = std::io::stdout().lock();
        let _ = handle.write_all(text.as_bytes());
        let _ = handle.flush();
    }
    std::process::exit(code);
}

fn missing_end_error(cli: &Cli) -> Option<clap::Error> {
    let (name, message) = match &cli.command {
        Command::Pause(args) if args.end.duration.is_none() && !args.end.indefinitely => (
            "pause",
            "choose how long to pause: add --for with a duration, such as --for 20m, or add --indefinitely",
        ),
        Command::Unblock(args) if args.end.duration.is_none() && !args.end.permanently => (
            "unblock",
            "choose how long to unblock: add --for with a duration, such as --for 20m, or add --permanently",
        ),
        _ => return None,
    };
    let mut command = Cli::command();
    let subcommand = command.find_subcommand_mut(name)?;
    Some(subcommand.error(clap::error::ErrorKind::MissingRequiredArgument, message))
}

pub fn parse() -> Cli {
    let result = Cli::try_parse().and_then(|cli| match missing_end_error(&cli) {
        Some(error) => Err(error),
        None => Ok(cli),
    });
    match result {
        Ok(cli) => cli,
        Err(error) => {
            let text = error.to_string();
            match error.kind() {
                clap::error::ErrorKind::DisplayHelp | clap::error::ErrorKind::DisplayVersion => {
                    write_exit(false, &text, 0)
                }
                _ => write_exit(true, &text, 64),
            }
        }
    }
}
