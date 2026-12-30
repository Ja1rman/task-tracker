package main

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"
)

func env(key, fallback string) string {
	if s := os.Getenv(key); s != "" {
		return s
	}
	return fallback
}

func main() {
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	if err := run(ctx); err != nil {
		log.Fatal(err)
	}
}

func run(ctx context.Context) error {
	ctx, stop := context.WithCancel(ctx)
	defer stop()
	var s store
	staticDir := os.Getenv("STATIC_DIR")
	serverErrors := make(chan error, 2)
	if dsn := os.Getenv("DATABASE_URL"); dsn != "" {
		db, err := sql.Open("postgres", dsn)
		if err != nil {
			return errors.New("invalid DATABASE_URL")
		}
		defer db.Close()
		db.SetMaxOpenConns(8)
		db.SetMaxIdleConns(2)
		p := postgres{db}
		s = p
		go func() {
			if err := prepare(ctx, p); err != nil {
				serverErrors <- err
			}
		}()
	} else {
		if os.Getenv("REQUIRE_DATABASE") == "true" {
			return errors.New("DATABASE_URL is required in this container")
		}
		local, err := openFileStore(env("DATA_FILE", "data/board.json"))
		if err != nil {
			return fmt.Errorf("local storage: %w", err)
		}
		s = local
		staticDir = env("STATIC_DIR", "../frontend/public")
	}

	version := env("APP_VERSION", "dev")
	server := &http.Server{
		Addr:              net.JoinHostPort(env("HOST", "127.0.0.1"), env("PORT", "3000")),
		Handler:           newHandler(s, version, staticDir),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      10 * time.Second,
		IdleTimeout:       60 * time.Second,
	}
	go func() {
		log.Printf("Поток %s · http://%s", version, server.Addr)
		serverErrors <- server.ListenAndServe()
	}()
	var err error
	select {
	case err = <-serverErrors:
	case <-ctx.Done():
	}
	stop()
	shutdown, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	return errors.Join(err, server.Shutdown(shutdown))
}

func prepare(ctx context.Context, p postgres) error {
	timeout, cancel := context.WithTimeout(ctx, 60*time.Second)
	defer cancel()
	for {
		err := p.init(timeout)
		if err == nil {
			log.Print("PostgreSQL ready")
			return nil
		}
		select {
		case <-timeout.Done():
			return fmt.Errorf("PostgreSQL initialization: %w", err)
		case <-time.After(2 * time.Second):
		}
	}
}
