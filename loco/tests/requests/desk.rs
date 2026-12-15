//! HTTP tests through Loco's test server: sign-in with the authenticity token, booking,
//! the JSON API's 401-before-CSRF rule and conditional GET.
use desk::{app::App, tasks::reset::Reset};
use loco_rs::{
    task::{Task, Vars},
    testing::{
        prelude::*,
        request::{request_with_config, RequestConfigBuilder},
    },
    TestServer,
};
use serial_test::serial;

async fn seed(ctx: &loco_rs::app::AppContext) {
    Reset.run(ctx, &Vars::default()).await.expect("reset");
}

fn token(html: &str) -> String {
    let marker = r#"name="authenticity_token" value=""#;
    let start = html.find(marker).expect("token field") + marker.len();
    html[start..].split('"').next().unwrap().to_string()
}

async fn sign_in(server: &TestServer, email: &str) {
    let page = server.get("/login").await;
    let res = server
        .post("/login")
        .form(&[("authenticity_token", token(&page.text())), ("email", email.into()), ("password", "password".into())])
        .await;
    assert_eq!(res.status_code(), 303, "sign-in redirects: {}", res.text().chars().take(300).collect::<String>());
}

fn cookies() -> loco_rs::testing::request::RequestConfig {
    RequestConfigBuilder::new().save_cookies(true).build()
}

#[tokio::test]
#[serial]
async fn lists_and_shows_seeded_workshops() {
    request::<App, _, _>(|server, ctx| async move {
        seed(&ctx).await;
        let list = server.get("/workshops").await;
        assert_eq!(list.status_code(), 200);
        assert!(list.text().contains("将棋入門ワークショップ"));
        assert!(list.text().contains(r#"href="/workshops/1""#));
        assert!(server.get("/workshops?q=TSUME").await.text().contains("Tsume Shogi Clinic"));
        assert!(server.get("/workshops?q=zzz").await.text().contains("No workshops found"));
        assert!(server.get("/workshops/2").await.text().contains("Remaining seats: 0"));
        assert_eq!(server.get("/workshops/999").await.status_code(), 404);
    })
    .await;
}

#[tokio::test]
#[serial]
async fn refuses_a_sign_in_without_the_token() {
    request_with_config::<App, _, _>(cookies(), |server, ctx| async move {
        seed(&ctx).await;
        server.get("/login").await;
        let res = server.post("/login").form(&[("email", "mei@example.test"), ("password", "password")]).await;
        assert!([400, 403, 422].contains(&res.status_code().as_u16()), "got {}", res.status_code());
        assert_eq!(server.get("/bookings").await.status_code(), 303, "still signed out");
    })
    .await;
}

#[tokio::test]
#[serial]
async fn member_books_the_last_seat_once() {
    request_with_config::<App, _, _>(cookies(), |server, ctx| async move {
        seed(&ctx).await;
        sign_in(&server, "mei@example.test").await;
        let page = server.get("/workshops/1").await;
        let t = token(&page.text());
        let res = server.post("/workshops/1/bookings").form(&[("authenticity_token", t.clone())]).await;
        assert_eq!(res.status_code(), 303);
        assert!(server.get("/bookings").await.text().contains("将棋入門ワークショップ"));
        let again = server.post("/workshops/1/bookings").form(&[("authenticity_token", t)]).await;
        assert_eq!(again.status_code(), 409);
        // ForegroundBlocking (test mode) ran the confirmation worker inline.
        let mail = std::fs::read_to_string("target/test-mail/booking-2.eml").expect("confirmation mail");
        assert!(mail.contains("X-Booking-Id: 2"));
        assert!(mail.contains("multipart/alternative"));
    })
    .await;
}

#[tokio::test]
#[serial]
async fn organizer_validation_rerenders_with_422() {
    request_with_config::<App, _, _>(cookies(), |server, ctx| async move {
        seed(&ctx).await;
        sign_in(&server, "organizer@example.test").await;
        let t = token(&server.get("/workshops/new").await.text());
        let bad = server
            .post("/workshops")
            .form(&[("authenticity_token", t.as_str()), ("title", ""), ("starts_at", "soon"), ("capacity", "0")])
            .await;
        assert_eq!(bad.status_code(), 422);
        assert!(bad.text().contains("Title is required"));
        let ok = server
            .post("/workshops")
            .form(&[("authenticity_token", t.as_str()), ("title", "Endgame Lab"), ("starts_at", "2030-01-02T10:00"), ("capacity", "5")])
            .await;
        assert_eq!(ok.status_code(), 303);
        assert_eq!(ok.header("location"), "/workshops/4");
    })
    .await;
}

#[tokio::test]
#[serial]
async fn api_answers_401_before_csrf_and_304_on_a_matching_etag() {
    request::<App, _, _>(|server, ctx| async move {
        seed(&ctx).await;
        let res = server.post("/api/workshops/1/bookings").await;
        assert_eq!(res.status_code(), 401);
        assert_eq!(res.json::<serde_json::Value>()["error"], "unauthorized");
        let first = server.get("/api/workshops/1").await;
        assert_eq!(first.json::<serde_json::Value>()["remaining"], 1);
        let etag = first.header("etag");
        let again = server.get("/api/workshops/1").add_header("if-none-match", etag).await;
        assert_eq!(again.status_code(), 304);
        assert_eq!(server.get("/api/nope").await.status_code(), 404);
    })
    .await;
}
