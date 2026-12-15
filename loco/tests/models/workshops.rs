use desk::models::workshops::{parse_starts_at, poster_extension, WorkshopForm, MAX_POSTER};

fn form(title: &str, starts_at: &str, capacity: &str) -> WorkshopForm {
    WorkshopForm { title: title.into(), starts_at: starts_at.into(), capacity: capacity.into(), poster: None }
}

#[test]
fn parses_form_times_as_utc() {
    assert_eq!(parse_starts_at("2026-12-20T10:00").unwrap().to_rfc3339(), "2026-12-20T10:00:00+00:00");
    assert!(parse_starts_at("2026-12-20T10:00:30Z").is_some());
    assert!(parse_starts_at("tomorrow").is_none());
}

#[test]
fn recognises_posters_by_magic_bytes() {
    assert_eq!(poster_extension(b"\x89PNG\r\n\x1a\nrest"), Some("png"));
    assert_eq!(poster_extension(b"\xff\xd8\xff\xe0"), Some("jpg"));
    assert_eq!(poster_extension(b"GIF89a"), None);
}

#[test]
fn validates_the_contract_rules() {
    assert!(form("Endgame", "2030-01-01T10:00", "5").validate(0).is_ok());
    let errors = form("", "nope", "501").validate(0).unwrap_err();
    assert_eq!(errors.len(), 3);
    assert!(form(&"x".repeat(121), "2030-01-01T10:00", "5").validate(0).is_err());
    assert!(form("Endgame", "2030-01-01T10:00", "2").validate(3).is_err(), "below booked seats");
    let mut big = form("Endgame", "2030-01-01T10:00", "5");
    big.poster = Some(vec![0x89; MAX_POSTER + 1]);
    assert!(big.validate(0).is_err());
}
