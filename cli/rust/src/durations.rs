use std::fmt;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct DurationError;

impl fmt::Display for DurationError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("invalid duration")
    }
}

impl std::error::Error for DurationError {}

const MAX_SECONDS: u32 = 86_400;

pub fn parse_duration(text: &str) -> Result<u32, DurationError> {
    let bytes = text.as_bytes();
    if bytes.is_empty() {
        return Err(DurationError);
    }
    let mut index = 0;
    let mut last_unit: Option<usize> = None;
    let mut total: u64 = 0;
    while index < bytes.len() {
        let digit_start = index;
        let mut value: u64 = 0;
        while index < bytes.len() && bytes[index].is_ascii_digit() {
            value = value
                .checked_mul(10)
                .and_then(|current| current.checked_add(u64::from(bytes[index] - b'0')))
                .ok_or(DurationError)?;
            index += 1;
        }
        if index == digit_start || index == bytes.len() {
            return Err(DurationError);
        }
        let (order, multiplier): (usize, u64) = match bytes[index] {
            b'h' => (0, 3600),
            b'm' => (1, 60),
            b's' => (2, 1),
            _ => return Err(DurationError),
        };
        index += 1;
        if let Some(previous) = last_unit {
            if order <= previous {
                return Err(DurationError);
            }
        }
        last_unit = Some(order);
        total = value
            .checked_mul(multiplier)
            .and_then(|part| total.checked_add(part))
            .ok_or(DurationError)?;
        if total > u64::from(MAX_SECONDS) {
            return Err(DurationError);
        }
    }
    if total == 0 {
        return Err(DurationError);
    }
    u32::try_from(total).map_err(|_| DurationError)
}

pub fn format_remaining(seconds: u64) -> String {
    if seconds < 60 {
        return format!("{seconds}s");
    }
    let minutes = seconds.div_ceil(60);
    if minutes < 60 {
        return format!("{minutes}m");
    }
    let hours = minutes / 60;
    let rest = minutes % 60;
    if rest == 0 {
        format!("{hours}h")
    } else {
        format!("{hours}h{rest}m")
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_valid_durations() {
        let cases = [
            ("1s", 1),
            ("30s", 30),
            ("86400s", 86_400),
            ("20m", 1200),
            ("5m", 300),
            ("90m", 5400),
            ("24h", 86_400),
            ("1h30m", 5400),
            ("1h30m10s", 5410),
            ("1h1s", 3601),
        ];
        for (text, expected) in cases {
            assert_eq!(parse_duration(text), Ok(expected), "{text}");
        }
    }

    #[test]
    fn rejects_invalid_durations() {
        let cases = [
            "",
            "0s",
            "0m",
            "25h",
            "20",
            "abc",
            "-5m",
            "1m1h",
            "5m5m",
            "99999999999999999999h",
            "86401s",
            "h",
            "1h30",
            "1h1h",
            "1s1m",
            "5m ",
            " 5m",
        ];
        for text in cases {
            assert!(parse_duration(text).is_err(), "{text}");
        }
    }

    #[test]
    fn formats_remaining_time() {
        let cases = [
            (0, "0s"),
            (1, "1s"),
            (45, "45s"),
            (59, "59s"),
            (60, "1m"),
            (61, "2m"),
            (720, "12m"),
            (1187, "20m"),
            (3600, "1h"),
            (5400, "1h30m"),
            (5401, "1h31m"),
            (86_400, "24h"),
        ];
        for (seconds, expected) in cases {
            assert_eq!(format_remaining(seconds), expected, "{seconds}");
        }
    }
}
