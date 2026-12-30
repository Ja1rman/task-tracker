package main

import (
	"context"
	"database/sql"
	_ "embed"
	"encoding/json"

	_ "github.com/lib/pq"
)

//go:embed schema.sql
var schema string

type postgres struct {
	db *sql.DB
}

func (p postgres) init(ctx context.Context) error {
	tx, err := p.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if _, err := tx.ExecContext(ctx, schema); err != nil {
		return err
	}
	b, err := seed()
	if err != nil {
		return err
	}
	result, err := tx.ExecContext(ctx, "INSERT INTO board (id, title, next_id) VALUES (1,$1,$2) ON CONFLICT DO NOTHING", b.Title, b.NextID)
	if err != nil {
		return err
	}
	created, err := result.RowsAffected()
	if err != nil {
		return err
	}
	// Сохранить исходный порядок при сортировке от новых к старым.
	// Если пользователь удалил все задачи, повторный запуск оставит доску пустой.
	if created == 1 {
		for i := len(b.Tasks) - 1; i >= 0; i-- {
			t := b.Tasks[i]
			_, err = tx.ExecContext(ctx, `INSERT INTO tasks
				(id, title, description, status, label, priority, assignee, due)
				VALUES ($1, $2, $3, $4, $5, $6, $7, NULLIF($8,'')::date)`,
				t.ID, t.Title, t.Description, t.Status, t.Label, t.Priority, t.Assignee, t.Due)
			if err != nil {
				return err
			}
		}
	}
	return tx.Commit()
}

func (p postgres) check(ctx context.Context) error {
	var id int
	return p.db.QueryRowContext(ctx, "SELECT id FROM board WHERE id = 1").Scan(&id)
}

func (p postgres) read(ctx context.Context) (Board, error) {
	var b Board
	var rows []byte
	err := p.db.QueryRowContext(ctx, `
		SELECT title, COALESCE((SELECT json_agg(t ORDER BY t.created_order DESC) FROM tasks t), '[]')
		FROM board WHERE id = 1`).Scan(&b.Title, &rows)
	if err != nil {
		return b, err
	}
	err = json.Unmarshal(rows, &b.Tasks)
	return b, err
}

func (p postgres) rename(ctx context.Context, title string) error {
	_, err := p.db.ExecContext(ctx, "UPDATE board SET title=$1 WHERE id=1", title)
	return err
}

func (p postgres) create(ctx context.Context, t Task) (int64, error) {
	// Выдача id и запись задачи атомарны даже при одновременных POST на разных репликах.
	var id int64
	err := p.db.QueryRowContext(ctx, `
		WITH allocated AS (UPDATE board SET next_id=next_id+1 WHERE id=1 RETURNING next_id-1 AS id)
		INSERT INTO tasks (id, title, description, status, label, priority, assignee, due)
		SELECT id, $1, $2, $3, $4, $5, $6, NULLIF($7,'')::date FROM allocated
		RETURNING id`, t.Title, t.Description, t.Status, t.Label, t.Priority, t.Assignee, t.Due).Scan(&id)
	return id, err
}

func (p postgres) replace(ctx context.Context, t Task) error {
	return changed(p.db.ExecContext(ctx, `
		UPDATE tasks SET title=$2, description=$3, status=$4, label=$5,
		priority=$6, assignee=$7, due=NULLIF($8,'')::date WHERE id=$1`,
		t.ID, t.Title, t.Description, t.Status, t.Label, t.Priority, t.Assignee, t.Due))
}

func (p postgres) remove(ctx context.Context, id int64) error {
	return changed(p.db.ExecContext(ctx, "DELETE FROM tasks WHERE id=$1", id))
}

func changed(result sql.Result, err error) error {
	if err != nil {
		return err
	}
	n, err := result.RowsAffected()
	if err == nil && n == 0 {
		return errNotFound
	}
	return err
}

// Отдельная агрегация для Prometheus не загружает описания задач в память.
func (p postgres) counts(ctx context.Context) (map[string]int, error) {
	rows, err := p.db.QueryContext(ctx, "SELECT status, count(*) FROM tasks GROUP BY status")
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	counts := make(map[string]int)
	for rows.Next() {
		var status string
		var n int
		if err := rows.Scan(&status, &n); err != nil {
			return nil, err
		}
		counts[status] = n
	}
	return counts, rows.Err()
}
