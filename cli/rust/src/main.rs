mod arguments;
mod connection;
mod durations;
mod messages;
mod signature;
mod text;

use std::io::{self, Write};

pub const VERSION: &str = match option_env!("HOLEBERRY_VERSION") {
    Some(version) => version,
    None => "dev",
};

fn main() {
    ignore_sigpipe();
    let cli = arguments::parse();
    let exit_code = run(cli);
    std::process::exit(exit_code);
}

fn ignore_sigpipe() {
    // SAFETY: ignoring SIGPIPE before any threads start cannot race.
    unsafe {
        libc::signal(libc::SIGPIPE, libc::SIG_IGN);
    }
}

fn write_stdout(bytes: &[u8]) -> io::Result<()> {
    let mut handle = io::stdout().lock();
    handle.write_all(bytes)?;
    handle.flush()
}

fn write_stderr(bytes: &[u8]) -> io::Result<()> {
    let mut handle = io::stderr().lock();
    handle.write_all(bytes)?;
    handle.flush()
}

fn emit_command_error(json: bool, error: messages::CommandError) -> i32 {
    let exit_code = error.exit_code();
    if json {
        let line = text::command_error_json(error.code(), error.text());
        let _ = write_stdout(line.as_bytes());
    } else {
        let line = format!("{}\n", error.text());
        let _ = write_stderr(line.as_bytes());
    }
    exit_code
}

fn run(cli: arguments::Cli) -> i32 {
    let json = cli.command.json();
    let request_line = messages::request_line(&cli.command);
    if request_line.len() > messages::MAX_REQUEST_LINE_BYTES {
        let _ = write_stderr(b"error: request line is longer than 65536 bytes\n");
        return 64;
    }
    let mut connection = match connection::Connection::open() {
        Ok(connection) => connection,
        Err(error) => return emit_command_error(json, error),
    };
    let raw = match connection.exchange(&request_line) {
        Ok(raw) => raw,
        Err(error) => return emit_command_error(json, error),
    };
    let reply = match messages::parse_reply(&raw, &cli.command) {
        Ok(reply) => reply,
        Err(error) => return emit_command_error(json, error),
    };
    emit_reply(json, &raw, &reply)
}

fn emit_reply(json: bool, raw: &[u8], reply: &messages::Reply) -> i32 {
    let exit_code = messages::exit_code_for_reply(reply);
    if json {
        let _ = write_stdout(raw);
        return exit_code;
    }
    match reply {
        messages::Reply::Failure { message, .. } => {
            let line = format!("{}\n", text::clean(message));
            let _ = write_stderr(line.as_bytes());
        }
        messages::Reply::Success { problems, data, .. } => {
            let rendered = text::render_reply(data);
            let stdout_text = format!("{rendered}\n");
            if write_stdout(stdout_text.as_bytes()).is_err() {
                return exit_code;
            }
            if !problems.is_empty() {
                let mut stderr_text = String::new();
                for problem in problems {
                    stderr_text.push_str(&text::clean(problem));
                    stderr_text.push('\n');
                }
                let _ = write_stderr(stderr_text.as_bytes());
            }
        }
    }
    exit_code
}
