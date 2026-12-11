package main

import (
	"context"
	"flag"
	"log/slog"
	"os"

	slogctx "github.com/veqryn/slog-context"
	"github.com/wim07101993/cardabase-app/backend/internal/config"
	"github.com/wim07101993/cardabase-app/backend/internal/server"
	_ "golang.org/x/crypto/x509roots/fallback" // CA bundle for FROM Scratch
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

	if err := server.Start(ctx, cfg); err != nil {
		logger.Error("error while running the server", slogctx.Err(err))
		os.Exit(1)
	}

	logger.Info("finished")
}
