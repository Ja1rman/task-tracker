package main

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"log"
	"mime"
	"net/http"
	"strconv"
	"strings"
	"time"
)

type api struct {
	store   store
	version string
}

func newHandler(s store, version, staticDir string) http.Handler {
	a := api{s, version}
	metrics := newMetrics(s)
	apiMux := http.NewServeMux()
	apiMux.HandleFunc("GET /api/version", func(w http.ResponseWriter, _ *http.Request) {
		reply(w, 200, map[string]string{"version": version})
	})
	apiMux.HandleFunc("GET /api/board", a.board)
	// Публичное демо получает только исходные примеры, даже если в БД есть рабочие задачи.
	apiMux.HandleFunc("GET /api/demo", func(w http.ResponseWriter, _ *http.Request) {
		b, err := seed()
		if err != nil {
			storageFailure(w, err)
			return
		}
		reply(w, 200, struct {
			Board
			Version string `json:"version"`
			Demo    bool   `json:"demo"`
		}{b.Board, version, true})
	})
	apiMux.HandleFunc("PATCH /api/board", a.rename)
	apiMux.HandleFunc("POST /api/tasks", a.saveTask)
	apiMux.HandleFunc("PUT /api/tasks/{id}", a.saveTask)
	apiMux.HandleFunc("DELETE /api/tasks/{id}", a.deleteTask)
	apiMux.HandleFunc("/api/", func(w http.ResponseWriter, _ *http.Request) {
		failure(w, 404, "Метод API не найден")
	})

	mux := http.NewServeMux()
	mux.Handle("/api/", metrics.record(apiMux))
	mux.HandleFunc("GET /metrics", metrics.expose)
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) {
		reply(w, 200, map[string]string{"status": "ok"})
	})
	mux.HandleFunc("GET /readyz", func(w http.ResponseWriter, r *http.Request) {
		if err := s.check(r.Context()); err != nil {
			failure(w, 503, "Хранилище недоступно")
			return
		}
		reply(w, 200, map[string]string{"status": "ready"})
	})
	if staticDir != "" {
		mux.Handle("/", http.FileServer(http.Dir(staticDir)))
	}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
		defer cancel()
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		mux.ServeHTTP(w, r.WithContext(ctx))
	})
}

func reply(w http.ResponseWriter, status int, value any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(value)
}

func failure(w http.ResponseWriter, status int, message string) {
	reply(w, status, map[string]string{"error": message})
}

func storageFailure(w http.ResponseWriter, err error) {
	if errors.Is(err, errNotFound) {
		failure(w, 404, errNotFound.Error())
		return
	}
	log.Printf("storage: %v", err)
	failure(w, 503, "Не удалось обратиться к хранилищу. Повторите попытку")
}

func decode(w http.ResponseWriter, r *http.Request, dest any) bool {
	mediaType, _, _ := mime.ParseMediaType(r.Header.Get("Content-Type"))
	if mediaType != "application/json" {
		failure(w, 415, "Ожидается Content-Type application/json")
		return false
	}
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 64<<10))
	dec.DisallowUnknownFields()
	err := dec.Decode(dest)
	if err == nil {
		err = dec.Decode(new(any))
		if err == io.EOF {
			return true
		}
	}
	var tooLarge *http.MaxBytesError
	if errors.As(err, &tooLarge) {
		failure(w, 413, "Слишком большой запрос")
	} else {
		failure(w, 400, "Проверьте поля и формат JSON")
	}
	return false
}

func (a api) board(w http.ResponseWriter, r *http.Request) {
	b, err := a.store.read(r.Context())
	if err != nil {
		storageFailure(w, err)
		return
	}
	reply(w, 200, struct {
		Board
		Version string `json:"version"`
	}{b, a.version})
}

func (a api) rename(w http.ResponseWriter, r *http.Request) {
	var input struct {
		Title string `json:"title"`
	}
	if !decode(w, r, &input) {
		return
	}
	input.Title = strings.TrimSpace(input.Title)
	if !validTitle(input.Title, 80) {
		failure(w, 400, "Введите название доски от 1 до 80 символов в одну строку")
		return
	}
	if err := a.store.rename(r.Context(), input.Title); err != nil {
		storageFailure(w, err)
		return
	}
	reply(w, 200, input)
}

func taskID(w http.ResponseWriter, r *http.Request) (int64, bool) {
	id, err := strconv.ParseInt(r.PathValue("id"), 10, 64)
	if err != nil || id < 1 {
		failure(w, 400, "Укажите числовой номер задачи")
		return 0, false
	}
	return id, true
}

func (a api) saveTask(w http.ResponseWriter, r *http.Request) {
	var t Task
	if !decode(w, r, &t) {
		return
	}
	if err := t.validate(); err != nil {
		failure(w, 400, err.Error())
		return
	}
	if r.Method == http.MethodPost {
		id, err := a.store.create(r.Context(), t)
		if err != nil {
			storageFailure(w, err)
			return
		}
		t.ID = id
		reply(w, 201, t)
		return
	}
	id, ok := taskID(w, r)
	if !ok {
		return
	}
	t.ID = id
	if err := a.store.replace(r.Context(), t); err != nil {
		storageFailure(w, err)
		return
	}
	reply(w, 200, t)
}

func (a api) deleteTask(w http.ResponseWriter, r *http.Request) {
	id, ok := taskID(w, r)
	if !ok {
		return
	}
	if err := a.store.remove(r.Context(), id); err != nil {
		storageFailure(w, err)
		return
	}
	w.WriteHeader(204)
}
