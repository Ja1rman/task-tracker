package main

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"slices"
	"sync"
)

// Локальная доска для одного процесса. Операции чтения и записи возвращают
// независимые снимки, поэтому HTTP-обработчики не делят изменяемые срезы.
type fileStore struct {
	mu   sync.Mutex
	path string
}

func openFileStore(path string) (*fileStore, error) {
	s := &fileStore{path: path}
	if err := os.MkdirAll(filepath.Dir(path), 0700); err != nil {
		return nil, err
	}
	_, err := s.load()
	if errors.Is(err, os.ErrNotExist) {
		initial, err := seed()
		if err != nil {
			return nil, err
		}
		return s, s.save(initial)
	}
	return s, err
}

func (s *fileStore) load() (snapshot, error) {
	var b snapshot
	data, err := os.ReadFile(s.path)
	if err != nil {
		return b, err
	}
	if err = json.Unmarshal(data, &b); err != nil {
		return b, err
	}
	if b.NextID < 1 || b.Tasks == nil || !validTitle(b.Title, 80) {
		return b, errors.New("invalid board file")
	}
	seen := make(map[int64]bool, len(b.Tasks))
	for i := range b.Tasks {
		task := &b.Tasks[i]
		if task.ID < 1 || task.ID >= b.NextID || seen[task.ID] || task.validate() != nil {
			return b, errors.New("invalid task in board file")
		}
		seen[task.ID] = true
	}
	return b, nil
}

func (s *fileStore) save(b snapshot) error {
	f, err := os.CreateTemp(filepath.Dir(s.path), ".board-*.tmp")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	if err = json.NewEncoder(f).Encode(b); err == nil {
		err = f.Sync()
	}
	closeErr := f.Close()
	if err != nil {
		return err
	}
	if closeErr != nil {
		return closeErr
	}
	return os.Rename(f.Name(), s.path)
}

func (s *fileStore) read(context.Context) (Board, error) {
	b, err := s.load()
	return b.Board, err
}

func (s *fileStore) check(ctx context.Context) error {
	_, err := s.read(ctx)
	return err
}

func (s *fileStore) update(fn func(*snapshot) error) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	b, err := s.load()
	if err != nil {
		return err
	}
	if err := fn(&b); err != nil {
		return err
	}
	return s.save(b)
}

func (s *fileStore) rename(_ context.Context, title string) error {
	return s.update(func(b *snapshot) error {
		b.Title = title
		return nil
	})
}

func (s *fileStore) create(_ context.Context, t Task) (int64, error) {
	err := s.update(func(b *snapshot) error {
		t.ID = b.NextID
		b.NextID++
		b.Tasks = append([]Task{t}, b.Tasks...)
		return nil
	})
	return t.ID, err
}

func (s *fileStore) replace(_ context.Context, t Task) error {
	return s.update(func(b *snapshot) error {
		for i, old := range b.Tasks {
			if old.ID == t.ID {
				b.Tasks[i] = t
				return nil
			}
		}
		return errNotFound
	})
}

func (s *fileStore) remove(_ context.Context, id int64) error {
	return s.update(func(b *snapshot) error {
		for i, t := range b.Tasks {
			if t.ID == id {
				b.Tasks = slices.Delete(b.Tasks, i, i+1)
				return nil
			}
		}
		return errNotFound
	})
}

func (s *fileStore) counts(ctx context.Context) (map[string]int, error) {
	b, err := s.read(ctx)
	if err != nil {
		return nil, err
	}
	counts := make(map[string]int)
	for _, t := range b.Tasks {
		counts[t.Status]++
	}
	return counts, nil
}
