//! write-service: everything that changes messages. The MCP server never calls it.
use axum::{
    Json, Router,
    extract::{Path, State},
    http::StatusCode,
    routing::{post, put},
};
use serde::{Deserialize, Serialize};
use sqlx::PgPool;

use crate::error::ApiError;

#[derive(Deserialize)]
struct NewMessage {
    user_id: i64,
    body: String,
}

#[derive(Deserialize)]
struct EditMessage {
    body: String,
}

#[derive(Deserialize)]
struct Reader {
    user_id: i64,
}

#[derive(Serialize)]
struct Created {
    id: i64,
}

#[derive(Serialize)]
struct Marked {
    marked: u64,
}

pub fn routes() -> Router<PgPool> {
    Router::new()
        .route("/messages", post(create))
        .route("/messages/{id}", put(edit).delete(remove))
        .route("/messages/read", post(mark_all_read))
}

async fn create(
    State(db): State<PgPool>,
    Json(new): Json<NewMessage>,
) -> Result<(StatusCode, Json<Created>), ApiError> {
    let id =
        sqlx::query_scalar("INSERT INTO messages (user_id, body) VALUES ($1, $2) RETURNING id")
            .bind(new.user_id)
            .bind(new.body.trim())
            .fetch_one(&db)
            .await?;
    Ok((StatusCode::CREATED, Json(Created { id })))
}

async fn edit(
    State(db): State<PgPool>,
    Path(id): Path<i64>,
    Json(change): Json<EditMessage>,
) -> Result<StatusCode, ApiError> {
    let done = sqlx::query("UPDATE messages SET body = $1 WHERE id = $2")
        .bind(change.body.trim())
        .bind(id)
        .execute(&db)
        .await?;
    found(done.rows_affected())
}

async fn remove(State(db): State<PgPool>, Path(id): Path<i64>) -> Result<StatusCode, ApiError> {
    let done = sqlx::query("DELETE FROM messages WHERE id = $1")
        .bind(id)
        .execute(&db)
        .await?;
    found(done.rows_affected())
}

/// Marks every message written by someone else as read by this user.
async fn mark_all_read(
    State(db): State<PgPool>,
    Json(reader): Json<Reader>,
) -> Result<Json<Marked>, ApiError> {
    let done = sqlx::query(
        "INSERT INTO message_reads (message_id, user_id)
         SELECT id, $1 FROM messages WHERE user_id <> $1
         ON CONFLICT DO NOTHING",
    )
    .bind(reader.user_id)
    .execute(&db)
    .await?;
    Ok(Json(Marked {
        marked: done.rows_affected(),
    }))
}

fn found(rows: u64) -> Result<StatusCode, ApiError> {
    if rows == 0 {
        Err(ApiError::not_found("message"))
    } else {
        Ok(StatusCode::NO_CONTENT)
    }
}
