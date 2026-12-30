//go:build integration

package main

import (
	"database/sql"
	"fmt"
	"net/url"
	"os"
	"testing"
	"time"
)

// Выполняется только с -tags=integration и TEST_DATABASE_URL.
// Для всех соединений теста создаётся отдельная временная схема.
func TestPostgres(t *testing.T) {
	dsn, err := url.Parse(os.Getenv("TEST_DATABASE_URL"))
	if err != nil || (dsn.Scheme != "postgres" && dsn.Scheme != "postgresql") {
		t.Fatal("set TEST_DATABASE_URL to a PostgreSQL test database")
	}
	ctx := t.Context()
	admin, err := sql.Open("postgres", dsn.String())
	if err != nil {
		t.Fatal(err)
	}
	defer admin.Close()
	name := fmt.Sprintf("potok_test_%d", time.Now().UnixNano())
	if _, err := admin.ExecContext(ctx, "CREATE SCHEMA "+name); err != nil {
		t.Fatal(err)
	}
	defer func() {
		if _, err := admin.ExecContext(ctx, "DROP SCHEMA "+name+" CASCADE"); err != nil {
			t.Error(err)
		}
	}()

	q := dsn.Query()
	q.Set("search_path", name)
	dsn.RawQuery = q.Encode()
	db, err := sql.Open("postgres", dsn.String())
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	p := postgres{db}
	errs := make(chan error, 2)
	for range 2 {
		go func() { errs <- p.init(ctx) }()
	}
	for range 2 {
		if err := <-errs; err != nil {
			t.Fatal(err)
		}
	}
	testCRUD(t, func() store {
		if err := p.init(ctx); err != nil {
			t.Fatal(err)
		}
		return p
	})
	testConcurrent(t, p)
}
