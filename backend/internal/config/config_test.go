package config

import (
	"os"
	"path/filepath"
	"testing"
)

func TestFileOnly(t *testing.T) {
	cfg, err := Load("../../config.json")
	if err != nil {
		t.Fatal(err)
	}
	if cfg.DB.ConnectionString == "" || cfg.HTTP.Port != 5054 || !cfg.Auth.Disabled {
		t.Fatalf("%+v", cfg)
	}
	if len(cfg.Auth.SigningAlgorithms) != 1 || cfg.Auth.SigningAlgorithms[0] != "RS256" {
		t.Fatalf("defaults not applied: %+v", cfg.Auth)
	}
}

func TestEnvOnly(t *testing.T) {
	dir := t.TempDir()
	t.Chdir(dir)
	t.Setenv("CARDABASE_DB_CONNECTION_STRING", "user=x host=db")
	t.Setenv("CARDABASE_HTTP_PORT", "8080")
	t.Setenv("CARDABASE_AUTH_ISSUER", "https://issuer.example")
	t.Setenv("CARDABASE_AUTH_AUDIENCES", "a@b,c@d")
	t.Setenv("CARDABASE_AUTH_CLIENT_ID", "id")
	t.Setenv("CARDABASE_AUTH_CLIENT_SECRET", "secret")
	cfg, err := Load("")
	if err != nil {
		t.Fatal(err)
	}
	if cfg.HTTP.Port != 8080 || len(cfg.Auth.Audiences) != 2 || cfg.Auth.Audiences[1] != "c@d" {
		t.Fatalf("%+v", cfg)
	}
	if err := cfg.Validate(); err != nil {
		t.Fatal(err)
	}
}

func TestEnvOverridesFile(t *testing.T) {
	dir := t.TempDir()
	if err := os.WriteFile(filepath.Join(dir, "config.json"), []byte(`{"http":{"port":1},"db":{"connectionString":"fromfile"},"auth":{"disabled":true}}`), 0o600); err != nil {
		t.Fatal(err)
	}
	t.Chdir(dir)
	t.Setenv("CARDABASE_HTTP_PORT", "9090")
	cfg, err := Load("")
	if err != nil {
		t.Fatal(err)
	}
	if cfg.HTTP.Port != 9090 || cfg.DB.ConnectionString != "fromfile" {
		t.Fatalf("%+v", cfg)
	}
}

func TestMissingExplicitFileFails(t *testing.T) {
	if _, err := Load("/nonexistent/config.json"); err == nil {
		t.Fatal("expected error")
	}
}

func TestYamlAndEmptyDirOk(t *testing.T) {
	dir := t.TempDir()
	if err := os.WriteFile(filepath.Join(dir, "config.yaml"), []byte("http:\n  port: 7000\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	t.Chdir(dir)
	cfg, err := Load("")
	if err != nil {
		t.Fatal(err)
	}
	if cfg.HTTP.Port != 7000 {
		t.Fatalf("%+v", cfg)
	}
}

func TestEnvFileOverridesEnvAndFile(t *testing.T) {
	dir := t.TempDir()
	secret := filepath.Join(dir, "client_secret")
	if err := os.WriteFile(secret, []byte("from-file\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "config.json"), []byte(`{"auth":{"clientSecret":"from-config"}}`), 0o600); err != nil {
		t.Fatal(err)
	}
	t.Chdir(dir)
	t.Setenv("CARDABASE_AUTH_CLIENT_SECRET", "from-env")
	t.Setenv("CARDABASE_AUTH_CLIENT_SECRET_FILE", secret)
	cfg, err := Load("")
	if err != nil {
		t.Fatal(err)
	}
	if cfg.Auth.ClientSecret != "from-file" {
		t.Fatalf("got %q", cfg.Auth.ClientSecret)
	}
}

func TestEnvFileTypedAndListValues(t *testing.T) {
	dir := t.TempDir()
	port := filepath.Join(dir, "port")
	auds := filepath.Join(dir, "audiences")
	if err := os.WriteFile(port, []byte("7654"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(auds, []byte("a@b,c@d\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	t.Chdir(dir)
	t.Setenv("CARDABASE_HTTP_PORT_FILE", port)
	t.Setenv("CARDABASE_AUTH_AUDIENCES_FILE", auds)
	cfg, err := Load("")
	if err != nil {
		t.Fatal(err)
	}
	if cfg.HTTP.Port != 7654 {
		t.Fatalf("port: %d", cfg.HTTP.Port)
	}
	if len(cfg.Auth.Audiences) != 2 || cfg.Auth.Audiences[1] != "c@d" {
		t.Fatalf("audiences: %#v", cfg.Auth.Audiences)
	}
}

func TestEnvFileMissingOrEmptyFails(t *testing.T) {
	t.Run("missing", func(t *testing.T) {
		t.Chdir(t.TempDir())
		t.Setenv("CARDABASE_DB_CONNECTION_STRING_FILE", "/nonexistent/secret")
		if _, err := Load(""); err == nil {
			t.Fatal("expected error")
		}
	})
	t.Run("empty", func(t *testing.T) {
		dir := t.TempDir()
		empty := filepath.Join(dir, "secret")
		if err := os.WriteFile(empty, []byte("\n"), 0o600); err != nil {
			t.Fatal(err)
		}
		t.Chdir(dir)
		t.Setenv("CARDABASE_DB_CONNECTION_STRING_FILE", empty)
		if _, err := Load(""); err == nil {
			t.Fatal("expected error")
		}
	})
}
