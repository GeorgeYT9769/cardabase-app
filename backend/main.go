package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"log/slog"
	"net/http"
	"os"

	"github.com/golang-migrate/migrate/v4"
	"github.com/jackc/pgx/v5/pgxpool"
	slogctx "github.com/veqryn/slog-context"
	"github.com/wim07101993/cardabase-app/backend/internal/api"
	"github.com/wim07101993/cardabase-app/backend/internal/api/generated"
	"github.com/wim07101993/cardabase-app/backend/internal/auth"
	"github.com/wim07101993/cardabase-app/backend/internal/config"
	"github.com/wim07101993/cardabase-app/backend/internal/logging"
	"github.com/wim07101993/cardabase-app/backend/internal/storage"
)

// The API is described in api/openapi-spec.yaml; the server that serves it is
// generated from that document into internal/api.
//go:generate go tool ogen --config ogen.yml --target internal/api/generated --package generated --clean openapi.yaml

// configPath is the file the configuration is read from. When it is not passed,
// the config package looks for one itself and falls back to the environment, so
// a container without a config file still starts. When it is passed, the file
// has to be there.
var configPath = flag.String("config", "",
	"Path to the config file. Defaults to a config.json (or .yaml, .toml) in the working directory or /etc/cardabase.")

func main() {
	ctx := context.Background()
	slog.SetDefault(slog.New(slog.NewJSONHandler(os.Stdout, &slog.HandlerOptions{Level: slog.LevelDebug})))

	flag.Parse()

	logger := slogctx.FromCtx(ctx)

	cfg, err := config.Load(*configPath)
	if err != nil {
		logger.Error("failed to load the configuration", slog.Any("error", err))
		os.Exit(1)
	}
	logger.Debug("configuration loaded", slog.Any("config", cfg.Redacted()))

	if err := cfg.Validate(); err != nil {
		logger.Error("the configuration is not valid", slog.Any("error", err))
		os.Exit(1)
	}

	// this is logged on every startup on purpose: an api which serves every
	// request without a token should be noticed the moment it happens, not once
	// somebody goes looking.
	if cfg.Auth.Disabled {
		logger.Warn("authentication is disabled, every request is served without a token. Never do this in production")
	}

	if err := runMigrations(ctx, cfg); err != nil {
		slog.Error("failed to run migrations", slogctx.Err(err))
		os.Exit(1)
	}
	if err := serveHttp(ctx, cfg); err != nil {
		slog.Error("failed to run http server", slogctx.Err(err))
		os.Exit(1)
	}
}

func runMigrations(ctx context.Context, cfg *config.Config) (err error) {
	slogctx.Info(ctx, "running migrations")

	runner, err := storage.NewMigrationRunner(cfg.DB.ConnectionString)
	if err != nil {
		return fmt.Errorf("failed to create migration runner: %w", err)
	}

	err = runner.Up()
	if err != nil {
		if errors.Is(err, migrate.ErrNoChange) {
			slogctx.Info(ctx, "migrations already up-to-date")
			return nil
		}
		return fmt.Errorf("failed to run migrations: %w", err)
	}

	slogctx.Info(ctx, "migrated successfully")
	return nil
}

func serveHttp(ctx context.Context, cfg *config.Config) (err error) {
	slogctx.Info(ctx, "starting http server")

	dbPool, err := pgxpool.New(ctx, cfg.DB.ConnectionString)
	if err != nil {
		return fmt.Errorf("failed to create database connection pool: %w", err)
	}

	tokenVerifier, err := auth.NewTokenVerifier(ctx,
		cfg.Auth.Issuer,
		cfg.Auth.ClientId,
		cfg.Auth.ClientSecret,
		cfg.Auth.Audiences,
		cfg.Auth.SigningAlgorithms,
	)
	if err != nil {
		return fmt.Errorf("failed to create token verifier: %w", err)
	}

	server, err := generated.NewServer(
		api.New(dbPool),
		api.NewSecurityHandler(tokenVerifier),
		generated.WithMiddleware(logging.AddOperationIdToContext()),
		generated.WithErrorHandler(api.ErrorHandler),
		generated.WithNotFound(api.NotFound),
		generated.WithMethodNotAllowed(api.MethodNotAllowed),
	)

	addr := fmt.Sprintf(":%d", cfg.HTTP.Port)

	slogctx.Info(ctx, "start listening for http requests", slog.String("addr", addr))
	err = http.ListenAndServe(addr,
		api.Cors(
			logging.Wrap(
				api.LimitRequestBody(10_000_000, server),
			),
		),
	)
	if err != nil {
		return fmt.Errorf("failed to listen for requests: %w", err)
	}
	return nil
}
