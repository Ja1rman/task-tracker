-- Сериализуем инициализацию на время транзакции при старте нескольких реплик.
SELECT pg_advisory_xact_lock(70686431);

CREATE TABLE IF NOT EXISTS board (
    id SMALLINT PRIMARY KEY CHECK (id = 1),
    title VARCHAR(80) NOT NULL,
    next_id BIGINT NOT NULL CHECK (next_id > 0)
);

CREATE TABLE IF NOT EXISTS tasks (
    id BIGINT PRIMARY KEY,
    created_order BIGINT GENERATED ALWAYS AS IDENTITY,
    title VARCHAR(160) NOT NULL,
    description VARCHAR(4000) NOT NULL,
    status TEXT NOT NULL CHECK (status IN ('todo', 'doing', 'review', 'done')),
    label TEXT NOT NULL,
    priority TEXT NOT NULL CHECK (priority IN ('low', 'medium', 'high')),
    assignee TEXT NOT NULL,
    due DATE
);
