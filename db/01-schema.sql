-- Runs once, the first time the Postgres container starts with an empty volume.
CREATE TABLE users (
    id         BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name       TEXT NOT NULL UNIQUE CHECK (length(name) BETWEEN 1 AND 50),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE messages (
    id         BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id    BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    body       TEXT NOT NULL CHECK (length(body) BETWEEN 1 AND 2000),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- One row = "this user has read this message".
CREATE TABLE message_reads (
    message_id BIGINT NOT NULL REFERENCES messages(id) ON DELETE CASCADE,
    user_id    BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    read_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (message_id, user_id)
);

-- Two database logins. The read-service (and so the MCP server and the LLM)
-- uses chat_reader, which Postgres itself will not allow to change anything.
-- 02-passwords.sh turns the logins on and gives them random passwords.
CREATE ROLE chat_reader;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO chat_reader;

CREATE ROLE chat_writer;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO chat_writer;

INSERT INTO users (name) VALUES ('alice'), ('bob'), ('carol');
INSERT INTO messages (user_id, body) VALUES
    (1, 'Hi all, is the demo still on Friday?'),
    (2, 'Yes, 3pm. I still need to finish the slides.'),
    (3, 'I can help with the slides tomorrow morning.'),
    (1, 'Great, thanks both!');
-- bob has read alice's first message; carol has read the first two
INSERT INTO message_reads (message_id, user_id) VALUES (1, 2), (1, 3), (2, 3);
