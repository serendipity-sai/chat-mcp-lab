//! One binary, three services. The SERVICE variable picks which one this
//! container runs, so docker-compose starts the same image three times.
mod error;
mod read;
mod users;
mod write;

use std::{env, time::Duration};

use axum::{Router, routing::get};
use sqlx::postgres::PgPoolOptions;

fn required(name: &str) -> String {
    env::var(name).unwrap_or_else(|_| panic!("{name} must be set"))
}

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let service = required("SERVICE");
    let port = env::var("PORT").unwrap_or_else(|_| "8080".into());

    let pool = PgPoolOptions::new()
        .max_connections(5)
        .acquire_timeout(Duration::from_secs(10))
        .connect(&required("DATABASE_URL"))
        .await?;

    let routes = match service.as_str() {
        "user" => users::routes(),
        "read" => read::routes(),
        "write" => write::routes(),
        other => return Err(format!("unknown SERVICE '{other}' (use user, read or write)").into()),
    };
    let app: Router = routes
        .route("/health", get(|| async { "ok" }))
        .with_state(pool);

    let listener = tokio::net::TcpListener::bind(format!("0.0.0.0:{port}")).await?;
    println!("{service}-service listening on port {port}");
    axum::serve(listener, app)
        .with_graceful_shutdown(shutdown())
        .await?;
    Ok(())
}

/// Docker sends SIGTERM on `docker compose stop`.
async fn shutdown() {
    use tokio::signal::unix::{SignalKind, signal};
    let mut term = signal(SignalKind::terminate()).expect("install SIGTERM handler");
    tokio::select! {
        _ = term.recv() => {}
        _ = tokio::signal::ctrl_c() => {}
    }
}
