package server

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net/http"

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

func Start(ctx context.Context, cfg *config.Config) error {
	if err := cfg.Validate(); err != nil {
		return fmt.Errorf("server configuration is not valid: %w", err)
	}

	if err := runMigrations(ctx, cfg); err != nil {
		return fmt.Errorf("failed to run migrations: %w", err)
	}

	if err := serveHttp(ctx, cfg); err != nil {
		return fmt.Errorf("failed to run http server: %w", err)
	}

	return nil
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
	if err != nil {
		return fmt.Errorf("failed to create the api server: %w", err)
	}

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
