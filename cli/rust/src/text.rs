use crate::durations::format_remaining;
use crate::messages::{
    BlockedReply, ClientsReply, PausedEntry, ReplyOk, ServerRow, StatsReply, StatusReply,
    StatusState,
};

pub fn clean(text: &str) -> String {
    text.chars()
        .filter(|character| {
            let code = u32::from(*character);
            !(code <= 0x1F || code == 0x7F || (0x80..=0x9F).contains(&code))
        })
        .collect()
}

pub fn date_text(value: &str) -> String {
    let cleaned = clean(value);
    let mut characters: Vec<char> = cleaned.chars().collect();
    if characters.len() > 10 && characters[10] == 'T' {
        characters[10] = ' ';
    }
    characters.truncate(16);
    characters.into_iter().collect()
}

pub fn window_text(value: &str) -> String {
    let cleaned = clean(value);
    if let Some(prefix) = cleaned.strip_suffix('h') {
        if !prefix.is_empty() && prefix.chars().all(|character| character.is_ascii_digit()) {
            if let Ok(number) = prefix.parse::<u64>() {
                if number == 1 {
                    return format!("{number} hour");
                }
                return format!("{number} hours");
            }
        }
    }
    cleaned
}

const MAX_COLUMN_WIDTH: usize = 64;

fn scalar_width(text: &str) -> usize {
    text.chars().count()
}

fn table_row(cells: &[String], widths: &[usize]) -> String {
    let mut line = String::new();
    for (index, cell) in cells.iter().enumerate() {
        if index > 0 {
            line.push_str("  ");
        }
        line.push_str(cell);
        if index + 1 < cells.len() {
            if let Some(width) = widths.get(index) {
                let padding = width.saturating_sub(scalar_width(cell));
                line.push_str(&" ".repeat(padding));
            }
        }
    }
    line.trim_end_matches(' ').to_string()
}

pub fn render_table(headers: &[&str], rows: &[Vec<String>]) -> String {
    let mut widths: Vec<usize> = headers.iter().map(|header| scalar_width(header)).collect();
    for row in rows {
        for (index, cell) in row.iter().enumerate() {
            if let Some(width) = widths.get_mut(index) {
                let length = scalar_width(cell);
                if length > *width {
                    *width = length;
                }
            }
        }
    }
    for width in &mut widths {
        *width = (*width).min(MAX_COLUMN_WIDTH);
    }
    let mut lines = Vec::with_capacity(rows.len() + 1);
    let header_cells: Vec<String> = headers.iter().map(|header| (*header).to_string()).collect();
    lines.push(table_row(&header_cells, &widths));
    for row in rows {
        lines.push(table_row(row, &widths));
    }
    lines.join("\n")
}

fn render_servers(servers: &[ServerRow]) -> String {
    if servers.is_empty() {
        return "No servers found.".to_string();
    }
    let rows: Vec<Vec<String>> = servers
        .iter()
        .map(|server| {
            vec![
                clean(&server.id),
                clean(&server.label),
                clean(&server.server_type),
                clean(&server.url),
            ]
        })
        .collect();
    render_table(&["ID", "NAME", "TYPE", "URL"], &rows)
}

fn partial_entry(entry: &PausedEntry) -> String {
    let server = clean(&entry.server);
    if entry.no_end {
        return format!("{server} (no end time)");
    }
    match entry.remaining_seconds {
        Some(seconds) => format!("{server} ({} left)", format_remaining(seconds)),
        None => format!("{server} (time left unknown)"),
    }
}

fn render_status(status: &StatusReply) -> String {
    match status.state {
        StatusState::Active => "Blocking is active.".to_string(),
        StatusState::Paused => match status.remaining_seconds {
            Some(seconds) => format!("Blocking is paused. {} left.", format_remaining(seconds)),
            None => "Blocking is paused. Time left is unknown.".to_string(),
        },
        StatusState::PausedNoEnd => "Blocking is paused with no end time.".to_string(),
        StatusState::PausedUnknownEnd => "Blocking is paused. Time left is unknown.".to_string(),
        StatusState::Partial => {
            let entries: Vec<String> = status.paused.iter().map(partial_entry).collect();
            format!(
                "Blocking is partially active. Paused: {}.",
                entries.join(", ")
            )
        }
    }
}

fn render_stats(stats: &StatsReply) -> String {
    let window = window_text(&stats.window);
    let mut lines = vec![
        format!("Queries in the last {}: {}", window, stats.queries),
        format!(
            "Blocked: {} ({:.1}%)",
            stats.blocked, stats.blocked_percentage
        ),
    ];
    if let Some(date) = &stats.gravity_last_updated {
        lines.push(format!("Gravity updated: {}", date_text(date)));
    }
    lines.join("\n")
}

fn render_blocked(blocked: &BlockedReply) -> String {
    if blocked.blocked.is_empty() {
        return "Nothing was blocked in the last hour.".to_string();
    }
    let rows: Vec<Vec<String>> = blocked
        .blocked
        .iter()
        .map(|entry| {
            vec![
                date_text(&entry.last_blocked),
                entry.count.to_string(),
                clean(&entry.domain),
                clean(&entry.last_device),
            ]
        })
        .collect();
    render_table(&["LAST BLOCKED", "COUNT", "DOMAIN", "DEVICE"], &rows)
}

fn render_clients(clients: &ClientsReply) -> String {
    if clients.clients.is_empty() {
        return "No devices found. Pi-hole can be set to hide its devices.".to_string();
    }
    let has_server = clients.clients.iter().any(|client| client.server.is_some());
    let mut headers = vec!["NAME", "IP", "QUERIES", "BLOCKED"];
    if has_server {
        headers.push("SERVER");
    }
    let rows: Vec<Vec<String>> = clients
        .clients
        .iter()
        .map(|client| {
            let name = match &client.name {
                Some(value) => clean(value),
                None => "-".to_string(),
            };
            let mut row = vec![
                name,
                clean(&client.ip),
                client.queries.to_string(),
                client.blocked.to_string(),
            ];
            if has_server {
                let server = match &client.server {
                    Some(value) => clean(value),
                    None => "-".to_string(),
                };
                row.push(server);
            }
            row
        })
        .collect();
    let table = render_table(&headers, &rows);
    format!("Last {}\n{table}", window_text(&clients.window))
}

pub fn render_reply(reply: &ReplyOk) -> String {
    match reply {
        ReplyOk::Servers(servers) => render_servers(servers),
        ReplyOk::Status(status) => render_status(status),
        ReplyOk::Stats(stats) => render_stats(stats),
        ReplyOk::Blocked(blocked) => render_blocked(blocked),
        ReplyOk::Clients(clients) => render_clients(clients),
        ReplyOk::Action(message) => clean(message),
    }
}

pub fn command_error_json(code: &str, text: &str) -> String {
    let quoted = serde_json::to_string(text).expect("string serialization cannot fail");
    format!(
        "{{\"version\":1,\"ok\":false,\"error\":{{\"code\":\"{code}\",\"message\":{quoted}}}}}\n"
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cleans_control_characters() {
        assert_eq!(clean("LG\u{1b}[31mTV\n\u{7f}\u{9b}"), "LG[31mTV");
        assert_eq!(clean("a\u{0}b\u{1f}c\u{7f}d\u{80}e\u{9f}f"), "abcdef");
        assert_eq!(clean("客厅电视📺"), "客厅电视📺");
        assert_eq!(clean("a\u{a0}b"), "a\u{a0}b");
    }

    #[test]
    fn formats_dates_and_windows() {
        assert_eq!(date_text("2026-12-28T14:03:11+01:00"), "2026-12-28 14:03");
        assert_eq!(date_text("2026-12-20T03:14:25+01:00"), "2026-12-20 03:14");
        assert_eq!(window_text("24h"), "24 hours");
        assert_eq!(window_text("1h"), "1 hour");
        assert_eq!(window_text("30m"), "30m");
    }
}
