//! user-service: who can chat.
use axum::{
    Json, Router,
    extract::{Path, State},
    http::StatusCode,
    routing::{delete, get},
};
use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use sqlx::{FromRow, PgPool};

use crate::error::ApiError;

#[derive(Serialize, FromRow)]
struct User {
    id: i64,
    name: String,
    created_at: DateTime<Utc>,
}

#[derive(Deserialize)]
struct NewUser {
    name: String,
}

pub fn routes() -> Router<PgPool> {
    Router::new()
        .route("/users", get(list).post(create))
        .route("/users/{id}", delete(remove))
}

async fn list(State(db): State<PgPool>) -> Result<Json<Vec<User>>, ApiError> {
    let users = sqlx::query_as("SELECT id, name, created_at FROM users ORDER BY id")
        .fetch_all(&db)
        .await?;
    Ok(Json(users))
}

async fn create(
    State(db): State<PgPool>,
    Json(new): Json<NewUser>,
) -> Result<(StatusCode, Json<User>), ApiError> {
    let user =
        sqlx::query_as("INSERT INTO users (name) VALUES ($1) RETURNING id, name, created_at")
            .bind(new.name.trim())
            .fetch_one(&db)
            .await?;
    Ok((StatusCode::CREATED, Json(user)))
}

/// Also deletes the user's messages (ON DELETE CASCADE in the schema).
async fn remove(State(db): State<PgPool>, Path(id): Path<i64>) -> Result<StatusCode, ApiError> {
    let done = sqlx::query("DELETE FROM users WHERE id = $1")
        .bind(id)
        .execute(&db)
        .await?;
    if done.rows_affected() == 0 {
        return Err(ApiError::not_found("user"));
    }
    Ok(StatusCode::NO_CONTENT)
}
