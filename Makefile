SHELL := /bin/bash
export CHECKPOINT_DISABLE := 1
export GOCACHE ?= $(CURDIR)/.local/go-build
APP_VERSION ?= $(shell cat VERSION)
export APP_VERSION
PORT ?= 3000

.PHONY: run test check check-infra test-db test-ui env up down
run:
	cd backend && HOST=127.0.0.1 PORT="$(PORT)" DATABASE_URL= REQUIRE_DATABASE=false go run .

test:
	cd backend && go mod verify && go vet -tags=integration ./... && go test -count=1 -race -cover ./...
	node --check frontend/public/app.js
	node --check frontend/public/icons.js
	node --check scripts/browser.cjs

check: test check-infra

check-infra:
	./scripts/check-infra.sh

test-db:
	./scripts/test-postgres.sh

test-ui:
	mkdir -p .local
	cd backend && go build -o ../.local/potok-ui .
	NODE_PATH="$(CURDIR)/.local/node_modules:$$NODE_PATH" node scripts/browser.cjs

env:
	@set -e; if [[ ! -e .env ]]; then \
		umask 077; set -C; password=$$(openssl rand -hex 32); \
		printf 'POSTGRES_PASSWORD=%s\n' "$$password" > .env; \
	fi

up: env
	docker compose up --build -d

down:
	docker compose down
