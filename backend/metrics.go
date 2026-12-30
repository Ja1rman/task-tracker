package main

import (
	"fmt"
	"maps"
	"net/http"
	"slices"
	"sync"
)

type metrics struct {
	store  store
	mu     sync.Mutex
	counts map[string]uint64
}

func newMetrics(s store) *metrics {
	return &metrics{store: s, counts: make(map[string]uint64)}
}

type response struct {
	http.ResponseWriter
	status int
}

func (r *response) WriteHeader(status int) {
	r.status = status
	r.ResponseWriter.WriteHeader(status)
}

func (m *metrics) record(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		rec := &response{ResponseWriter: w, status: 200}
		next.ServeHTTP(rec, r)
		method := r.Method
		switch method {
		case "GET", "HEAD", "POST", "PUT", "DELETE", "PATCH":
		default:
			method = "OTHER"
		}
		key := fmt.Sprintf(`potok_http_requests_total{method="%s",status="%d"}`, method, rec.status)
		m.mu.Lock()
		m.counts[key]++
		m.mu.Unlock()
	})
}

func (m *metrics) expose(w http.ResponseWriter, r *http.Request) {
	counts, err := m.store.counts(r.Context())
	if err != nil {
		storageFailure(w, err)
		return
	}
	m.mu.Lock()
	requests := maps.Clone(m.counts)
	m.mu.Unlock()

	w.Header().Set("Content-Type", "text/plain; version=0.0.4; charset=utf-8")
	fmt.Fprintln(w, "# HELP potok_http_requests_total Completed API requests on this replica.")
	fmt.Fprintln(w, "# TYPE potok_http_requests_total counter")
	for _, key := range slices.Sorted(maps.Keys(requests)) {
		fmt.Fprintf(w, "%s %d\n", key, requests[key])
	}
	fmt.Fprintln(w, "# HELP potok_tasks Tasks by status on the shared board.")
	fmt.Fprintln(w, "# TYPE potok_tasks gauge")
	for _, status := range statuses {
		fmt.Fprintf(w, "potok_tasks{status=%q} %d\n", status, counts[status])
	}
}
