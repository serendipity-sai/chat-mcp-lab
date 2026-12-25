use axum::{
    http::StatusCode,
    response::{IntoResponse, Response},
};

/// Lets handlers use `?` on database calls and still return a sensible status.
pub struct ApiError(StatusCode, String);

impl ApiError {
    pub fn not_found(what: &str) -> Self {
        Self(StatusCode::NOT_FOUND, format!("{what} not found"))
    }
}

impl From<sqlx::Error> for ApiError {
    fn from(err: sqlx::Error) -> Self {
        if let sqlx::Error::Database(db) = &err {
            if db.is_unique_violation() {
                return Self(StatusCode::CONFLICT, "already exists".into());
            }
            if db.is_foreign_key_violation() {
                return Self(StatusCode::BAD_REQUEST, "no such user or message".into());
            }
            if db.is_check_violation() {
                return Self(StatusCode::BAD_REQUEST, "text is empty or too long".into());
            }
        }
        eprintln!("database error: {err}");
        Self(StatusCode::INTERNAL_SERVER_ERROR, "database error".into())
    }
}

impl IntoResponse for ApiError {
    fn into_response(self) -> Response {
        (self.0, self.1).into_response()
    }
}
