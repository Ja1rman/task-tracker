package main

import (
	"context"
	_ "embed"
	"encoding/json"
	"errors"
	"fmt"
	"slices"
	"strings"
	"time"
	"unicode/utf8"
)

//go:embed seed.json
var seedJSON []byte

type Task struct {
	ID          int64  `json:"id"`
	Title       string `json:"title"`
	Description string `json:"description"`
	Status      string `json:"status"`
	Label       string `json:"label"`
	Priority    string `json:"priority"`
	Assignee    string `json:"assignee"`
	Due         string `json:"due"`
}

type Board struct {
	Title string `json:"title"`
	Tasks []Task `json:"tasks"`
}

var statuses = []string{"todo", "doing", "review", "done"}
var errNotFound = errors.New("Задача не найдена")

type store interface {
	check(context.Context) error
	counts(context.Context) (map[string]int, error)
	read(context.Context) (Board, error)
	rename(context.Context, string) error
	create(context.Context, Task) (int64, error)
	replace(context.Context, Task) error
	remove(context.Context, int64) error
}

func validTitle(s string, max int) bool {
	return s != "" && utf8.RuneCountInString(s) <= max && !strings.ContainsAny(s, "\x00\r\n")
}

func (t *Task) validate() error {
	t.Title = strings.TrimSpace(t.Title)
	t.Description = strings.TrimSpace(t.Description)
	switch {
	case !validTitle(t.Title, 160):
		return errors.New("Введите название задачи от 1 до 160 символов в одну строку")
	case utf8.RuneCountInString(t.Description) > 4000 || strings.ContainsRune(t.Description, '\x00'):
		return errors.New("Описание должно содержать до 4000 символов без нулевого байта")
	case !slices.Contains(statuses, t.Status):
		return errors.New("Выберите статус задачи")
	case !slices.Contains([]string{"Дизайн", "Разработка", "Маркетинг", "Контент", "Аналитика"}, t.Label):
		return errors.New("Выберите категорию задачи")
	case !slices.Contains([]string{"low", "medium", "high"}, t.Priority):
		return errors.New("Выберите приоритет задачи")
	case !slices.Contains([]string{"", "anna", "max", "lena", "artem", "sofia"}, t.Assignee):
		return errors.New("Выберите исполнителя из команды")
	}
	if t.Due != "" {
		date, err := time.Parse(time.DateOnly, t.Due)
		if err != nil || date.Year() < 1 {
			return errors.New("Укажите дату в формате ГГГГ-ММ-ДД")
		}
	}
	return nil
}

// nextId сохраняется даже после удаления последней задачи.
type snapshot struct {
	Board
	NextID int64 `json:"nextId"`
}

func seed() (snapshot, error) {
	var b snapshot
	if err := json.Unmarshal(seedJSON, &b); err != nil {
		return b, err
	}
	b.NextID = 1
	seen := map[int64]bool{}
	if !validTitle(b.Title, 80) || b.Tasks == nil {
		return b, errors.New("invalid initial board")
	}
	for i, t := range b.Tasks {
		if t.ID < 1 || seen[t.ID] {
			return b, fmt.Errorf("invalid task id %d", t.ID)
		}
		if err := b.Tasks[i].validate(); err != nil {
			return b, fmt.Errorf("seed task %d: %w", t.ID, err)
		}
		seen[t.ID] = true
		b.NextID = max(b.NextID, t.ID+1)
	}
	return b, nil
}
