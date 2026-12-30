package main

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"sync"
	"testing"
)

func local(t *testing.T, path string) *fileStore {
	t.Helper()
	s, err := openFileStore(path)
	if err != nil {
		t.Fatal(err)
	}
	return s
}

func request(t *testing.T, h http.Handler, method, path, body string, status int) string {
	t.Helper()
	req := httptest.NewRequest(method, path, strings.NewReader(body))
	if body != "" {
		req.Header.Set("Content-Type", "application/json; charset=utf-8")
	}
	w := httptest.NewRecorder()
	h.ServeHTTP(w, req)
	if w.Code != status {
		t.Fatalf("%s %s: got %d %q, want %d", method, path, w.Code, w.Body, status)
	}
	if status >= 400 {
		var e struct{ Error string }
		if err := json.Unmarshal(w.Body.Bytes(), &e); err != nil || e.Error == "" {
			t.Fatalf("missing JSON error: %v", w.Body)
		}
	}
	return w.Body.String()
}

func parse[T any](t *testing.T, data string) T {
	t.Helper()
	var v T
	if err := json.Unmarshal([]byte(data), &v); err != nil {
		t.Fatal(err)
	}
	return v
}

const example = `{"title":"  Новый этап  ","status":"doing","priority":"medium","label":"Дизайн","description":"Детали","due":"2028-02-29","assignee":"anna"}`

func TestLocalAPI(t *testing.T) {
	path := filepath.Join(t.TempDir(), "data", "board.json")
	testCRUD(t, func() store { return local(t, path) })
}

func TestDemoIsIsolated(t *testing.T) {
	h := newHandler(local(t, filepath.Join(t.TempDir(), "board.json")), "release", "")
	before := request(t, h, "GET", "/api/demo", "", 200)
	request(t, h, "POST", "/api/tasks", example, 201)
	request(t, h, "PATCH", "/api/board", `{"title":"Закрытая доска"}`, 200)
	type demo struct {
		Board
		Version string
		Demo    bool
	}
	b := parse[demo](t, before)
	if !b.Demo || b.Version != "release" || len(b.Tasks) == 0 || request(t, h, "GET", "/api/demo", "", 200) != before {
		t.Fatal("demo must only contain the release's sample tasks")
	}
	request(t, h, "POST", "/api/demo", example, 404)
}

func testCRUD(t *testing.T, open func() store) {
	h := newHandler(open(), "v1", "")
	request(t, h, "GET", "/healthz", "", 200)
	request(t, h, "GET", "/readyz", "", 200)
	if got := request(t, h, "GET", "/api/version", "", 200); strings.TrimSpace(got) != `{"version":"v1"}` {
		t.Fatal(got)
	}
	get := func() Board {
		return parse[Board](t, request(t, h, "GET", "/api/board", "", 200))
	}
	initial, err := seed()
	if err != nil {
		t.Fatal(err)
	}
	if got := get(); !reflect.DeepEqual(got, initial.Board) {
		t.Fatalf("wrong initial board: %+v", got)
	}
	request(t, h, "PATCH", "/api/board", `{"title":"  Бэклог  "}`, 200)
	task := parse[Task](t, request(t, h, "POST", "/api/tasks", example, 201))
	if task.ID != initial.NextID || task.Title != "Новый этап" || get().Tasks[0] != task {
		t.Fatalf("wrong new task: %+v", task)
	}
	url := fmt.Sprintf("/api/tasks/%d", task.ID)
	task.Status = "review"
	task.Due = ""
	task.Assignee = ""
	body, _ := json.Marshal(task)
	if got := parse[Task](t, request(t, h, "PUT", url, string(body), 200)); got != task {
		t.Fatalf("wrong update: %+v", got)
	}
	metrics := request(t, h, "GET", "/metrics", "", 200)
	if !strings.Contains(metrics, `potok_http_requests_total{method="POST",status="201"} 1`) {
		t.Fatal(metrics)
	}
	board := get()
	for _, status := range statuses {
		n := 0
		for _, task := range board.Tasks {
			if task.Status == status {
				n++
			}
		}
		if !strings.Contains(metrics, fmt.Sprintf("potok_tasks{status=%q} %d\n", status, n)) {
			t.Errorf("missing count for %s", status)
		}
	}
	// Повторное открытие того же хранилища новой версией приложения.
	h = newHandler(open(), "v2", "")
	if b := get(); b.Title != "Бэклог" || b.Tasks[0] != task || !reflect.DeepEqual(b.Tasks[1:], initial.Tasks) {
		t.Fatalf("wrong persistent state: %+v", b)
	}
	for _, existing := range get().Tasks {
		request(t, h, "DELETE", fmt.Sprintf("/api/tasks/%d", existing.ID), "", 204)
	}
	request(t, h, "DELETE", url, "", 404)
	request(t, h, "PUT", url, example, 404)
	h = newHandler(open(), "v3", "")
	if b := get(); b.Tasks == nil || len(b.Tasks) != 0 {
		t.Fatalf("deleted tasks reappeared: %+v", b)
	}
	next := parse[Task](t, request(t, h, "POST", "/api/tasks", example, 201))
	if next.ID <= task.ID {
		t.Fatal("reused a deleted ID")
	}
}

func TestValidation(t *testing.T) {
	h := newHandler(local(t, filepath.Join(t.TempDir(), "board.json")), "dev", "")
	before := request(t, h, "GET", "/api/board", "", 200)
	for _, input := range []string{
		`{}`, `{`, example + `{}`, `{"unknown":true}`,
		strings.Replace(example, "Новый этап", " ", 1),
		strings.Replace(example, "Новый этап", strings.Repeat("я", 161), 1),
		strings.Replace(example, "Новый этап", `a\u0000b`, 1),
		strings.Replace(example, "Детали", strings.Repeat("я", 4001), 1),
		strings.Replace(example, "doing", "started", 1),
		strings.Replace(example, "medium", "urgent", 1),
		strings.Replace(example, "Дизайн", "Новая", 1),
		strings.Replace(example, "2028", "2027", 1),
		strings.Replace(example, "anna", "unknown", 1),
	} {
		request(t, h, "POST", "/api/tasks", input, 400)
	}
	request(t, h, "PATCH", "/api/board", `{"title":"    "}`, 400)
	request(t, h, "POST", "/api/tasks", "", 415)
	request(t, h, "POST", "/api/tasks", `{"title":"`+strings.Repeat("x", 70000)+`"}`, 413)
	request(t, h, "DELETE", "/api/tasks/abc", "", 400)
	request(t, h, "PUT", "/api/tasks/0", example, 400)
	if after := request(t, h, "GET", "/api/board", "", 200); after != before {
		t.Fatal("invalid request changed the board")
	}
}

func TestConcurrentWrites(t *testing.T) {
	s := local(t, filepath.Join(t.TempDir(), "board.json"))
	testConcurrent(t, s)
}

func testConcurrent(t *testing.T, s store) {
	const count = 20
	ctx := t.Context()
	before, err := s.read(ctx)
	if err != nil {
		t.Fatal(err)
	}
	var wg sync.WaitGroup
	task := parse[Task](t, example)
	for range count {
		wg.Add(1)
		go func() {
			defer wg.Done()
			if _, err := s.create(ctx, task); err != nil {
				t.Error(err)
			}
		}()
	}
	wg.Wait()
	after, err := s.read(ctx)
	if err != nil {
		t.Fatal(err)
	}
	ids := map[int64]bool{}
	for _, task := range after.Tasks {
		ids[task.ID] = true
	}
	if len(ids) != len(before.Tasks)+count {
		t.Fatal("lost task or duplicate ID")
	}
}

func TestBrokenFile(t *testing.T) {
	path := filepath.Join(t.TempDir(), "board.json")
	h := newHandler(local(t, path), "dev", "")
	if err := os.WriteFile(path, []byte("{"), 0600); err != nil {
		t.Fatal(err)
	}
	request(t, h, "GET", "/healthz", "", 200)
	request(t, h, "GET", "/readyz", "", 503)
	request(t, h, "GET", "/api/board", "", 503)
	request(t, h, "POST", "/api/tasks", example, 503)
	if _, err := openFileStore(path); err == nil {
		t.Fatal("invalid board silently reset")
	}
}

func TestStaticFiles(t *testing.T) {
	public := t.TempDir()
	if err := os.WriteFile(filepath.Join(public, "index.html"), []byte("Поток"), 0600); err != nil {
		t.Fatal(err)
	}
	h := newHandler(local(t, filepath.Join(t.TempDir(), "board.json")), "dev", public)
	if got := request(t, h, "GET", "/", "", 200); got != "Поток" {
		t.Fatal(got)
	}
	request(t, h, "GET", "/api/board", "", 200)
}

func TestInvalidSnapshot(t *testing.T) {
	path := filepath.Join(t.TempDir(), "board.json")
	s := local(t, path)
	for _, corrupt := range []func(*snapshot){
		func(b *snapshot) { b.NextID = b.Tasks[0].ID },
		func(b *snapshot) { b.Tasks[1].ID = b.Tasks[0].ID },
		func(b *snapshot) { b.Tasks[0].Assignee = "unknown" },
		func(b *snapshot) { b.Tasks[0].Due = "2026-02-31" },
	} {
		b, err := seed()
		if err != nil {
			t.Fatal(err)
		}
		corrupt(&b)
		if err = s.save(b); err != nil {
			t.Fatal(err)
		}
		if _, err := s.load(); err == nil {
			t.Fatal("invalid snapshot accepted")
		}
	}
}
