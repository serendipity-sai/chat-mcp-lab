//! read-service: SELECT only. Connects as chat_reader, which cannot write.
use axum::{
    Json, Router,
    extract::{Query, State},
    routing::get,
};
use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use sqlx::{FromRow, PgPool};

use crate::error::ApiError;

#[derive(Serialize, FromRow)]
struct Message {
    id: i64,
    user_id: i64,
    author: String,
    body: String,
    created_at: DateTime<Utc>,
    read_by: Vec<String>,
}

#[derive(Deserialize)]
struct Filter {
    /// Only messages by this author (exact name).
    author: Option<String>,
    /// Only messages containing this text, ignoring case.
    search: Option<String>,
    /// true = only messages nobody has read yet.
    #[serde(default)]
    unread_only: bool,
    limit: Option<i64>,
}

#[derive(Serialize, FromRow)]
struct UserStats {
    name: String,
    messages_sent: i64,
    messages_read: i64,
    messages_unread: i64,
}

#[derive(Serialize, FromRow)]
struct Totals {
    users_rows: i64,
    messages_rows: i64,
    message_reads_rows: i64,
    messages_read_by_someone: i64,
}

#[derive(Serialize)]
struct Stats {
    #[serde(flatten)]
    totals: Totals,
    messages_read_by_nobody: i64,
    per_user: Vec<UserStats>,
}

pub fn routes() -> Router<PgPool> {
    Router::new()
        .route("/messages", get(messages))
        .route("/stats", get(stats))
}

/// Newest first.
async fn messages(
    State(db): State<PgPool>,
    Query(f): Query<Filter>,
) -> Result<Json<Vec<Message>>, ApiError> {
    let rows = sqlx::query_as(
        "SELECT m.id, m.user_id, u.name AS author, m.body, m.created_at,
                ARRAY(SELECT ru.name FROM message_reads r JOIN users ru ON ru.id = r.user_id
                      WHERE r.message_id = m.id ORDER BY ru.name) AS read_by
         FROM messages m JOIN users u ON u.id = m.user_id
         WHERE ($1::text IS NULL OR u.name = $1)
           AND ($2::text IS NULL OR strpos(lower(m.body), lower($2)) > 0)
           AND (NOT $3 OR NOT EXISTS (SELECT 1 FROM message_reads r WHERE r.message_id = m.id))
         ORDER BY m.id DESC
         LIMIT $4",
    )
    .bind(f.author)
    .bind(f.search)
    .bind(f.unread_only)
    .bind(f.limit.unwrap_or(50).clamp(1, 200))
    .fetch_all(&db)
    .await?;
    Ok(Json(rows))
}

async fn stats(State(db): State<PgPool>) -> Result<Json<Stats>, ApiError> {
    let totals: Totals = sqlx::query_as(
        "SELECT (SELECT count(*) FROM users)         AS users_rows,
                (SELECT count(*) FROM messages)      AS messages_rows,
                (SELECT count(*) FROM message_reads) AS message_reads_rows,
                (SELECT count(DISTINCT message_id) FROM message_reads) AS messages_read_by_someone",
    )
    .fetch_one(&db)
    .await?;

    // "unread" for a user = messages by other people that this user has not read
    let per_user = sqlx::query_as(
        "SELECT name, sent AS messages_sent, read AS messages_read,
                total - sent - read AS messages_unread
         FROM (SELECT u.id, u.name,
                      (SELECT count(*) FROM messages) AS total,
                      (SELECT count(*) FROM messages m WHERE m.user_id = u.id) AS sent,
                      (SELECT count(*) FROM message_reads r WHERE r.user_id = u.id) AS read
               FROM users u) t
         ORDER BY id",
    )
    .fetch_all(&db)
    .await?;

    Ok(Json(Stats {
        messages_read_by_nobody: totals.messages_rows - totals.messages_read_by_someone,
        totals,
        per_user,
    }))
}
