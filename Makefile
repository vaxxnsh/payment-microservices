SERVICE ?= wallet
DB_URL  ?= postgres://payments:payments@localhost:5432/$(SERVICE)?sslmode=disable
MIGRATE := migrate -path db/$(SERVICE)/migrations -database "$(DB_URL)"

.PHONY: help migrate-up migrate-down migrate-version migrate-new generate test run-wallet run-auth run-gateway keys

help:
	@echo "Available targets:"
	@echo "  migrate-up       Apply migrations (SERVICE=wallet)"
	@echo "  migrate-down     Roll back one migration (SERVICE=wallet)"
	@echo "  migrate-version  Show migration version (SERVICE=wallet)"
	@echo "  migrate-new      Create a new migration (name=..., SERVICE=wallet)"
	@echo "  generate         Regenerate Go code with sqlc and buf"
	@echo "  test             Run Go tests (PKGS=./..., TESTFLAGS=...)"
	@echo "  run-wallet       Build and run the wallet service"
	@echo "  run-auth         Build and run the auth service"
	@echo "  run-gateway      Build and run the gateway service"
	@echo "  keys             Generate auth signing keys"
	@echo ""
	@echo "Variables: SERVICE, DB_URL, PKGS, TESTFLAGS, VERSION"

migrate-up:
	@$(MIGRATE) up

migrate-down:
	@$(MIGRATE) down 1

migrate-version:
	@$(MIGRATE) version

migrate-new:
	@test -n "$(name)" || (echo "usage: make migrate-new name=add_something" && exit 1)
	migrate create -ext sql -dir db/$(SERVICE)/migrations -seq $(name)

# Regenerate the Go code for every service's SQL queries.
# Regenerate the Go code for every service's SQL queries, and for our
# protobuf contracts, as long as they pass buf's lint rules.
generate:
	@sqlc generate
	@buf lint
	@buf generate


# Integration tests use the local Docker Postgres. Without this URL they skip.
WALLET_TEST_DATABASE_URL ?= postgres://payments:payments@localhost:5432/wallet?sslmode=disable
AUTH_TEST_DATABASE_URL ?= postgres://payments:payments@localhost:5432/auth?sslmode=disable
TRANSFER_TEST_DATABASE_URL ?= postgres://payments:payments@localhost:5432/transfer?sslmode=disable
# Redis database 1, so tests never touch the services' data in database 0.
REDIS_TEST_URL ?= redis://localhost:6379/1
# Tests create streams of their own, with random names, and delete them.
NATS_TEST_URL ?= nats://localhost:4222

export WALLET_TEST_DATABASE_URL AUTH_TEST_DATABASE_URL TRANSFER_TEST_DATABASE_URL REDIS_TEST_URL NATS_TEST_URL

# Run part of the suite with PKGS=./internal/wallet TESTFLAGS='-run Transfer'.
PKGS ?= ./...

test:
	@go test -count=1 $(TESTFLAGS) $(PKGS)

# Run the wallet service against the local database, stamped with a git version.
VERSION ?= $(shell git describe --always --dirty)

run-wallet:
	@go build -ldflags "-X main.version=$(VERSION)" -o bin/wallet ./cmd/wallet
	@WALLET_DATABASE_URL="$(DB_URL)" \
		WALLET_AUTH_PUBLIC_KEY_FILE=secrets/auth_ed25519.pub.pem ./bin/wallet

run-auth:
	@go build -ldflags "-X main.version=$(VERSION)" -o bin/auth ./cmd/auth
	@AUTH_DATABASE_URL="postgres://payments:payments@localhost:5432/auth?sslmode=disable" \
		AUTH_PRIVATE_KEY_FILE=secrets/auth_ed25519.pem ./bin/auth

# The public API on port 8080, in front of the other two.
run-gateway:
	@go build -ldflags "-X main.version=$(VERSION)" -o bin/gateway ./cmd/gateway
	@GATEWAY_AUTH_PUBLIC_KEY_FILE=secrets/auth_ed25519.pub.pem ./bin/gateway

# A new Ed25519 key pair for signing access tokens, readable only by you. The
# auth service gets the private key, every other service the public one.
keys:
	@mkdir -p secrets
	@test ! -e secrets/auth_ed25519.pem || (echo "secrets/auth_ed25519.pem exists, keeping it" && exit 1)
	@umask 077 && openssl genpkey -algorithm ed25519 -out secrets/auth_ed25519.pem
	@openssl pkey -in secrets/auth_ed25519.pem -pubout -out secrets/auth_ed25519.pub.pem
	@ls -l secrets
