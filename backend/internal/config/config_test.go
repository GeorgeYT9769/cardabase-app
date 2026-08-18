package config

import (
	"os"
	"path/filepath"
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

func TestFileOnly(t *testing.T) {
	cfg, err := Load("../../config.json")
	require.NoError(t, err)

	assert.NotEmpty(t, cfg.DB.ConnectionString)
	assert.Equal(t, 5054, cfg.HTTP.Port)
	assert.Equal(t, []string{"RS256"}, cfg.Auth.SigningAlgorithms, "the defaults were not applied")
}

func TestEnvOnly(t *testing.T) {
	t.Chdir(t.TempDir())
	t.Setenv("CARDABASE_DB_CONNECTION_STRING", "user=x host=db")
	t.Setenv("CARDABASE_HTTP_PORT", "8080")
	t.Setenv("CARDABASE_AUTH_ISSUER", "https://issuer.example")
	t.Setenv("CARDABASE_AUTH_AUDIENCES", "a@b,c@d")
	t.Setenv("CARDABASE_AUTH_CLIENT_ID", "id")
	t.Setenv("CARDABASE_AUTH_CLIENT_SECRET", "secret")

	cfg, err := Load("")
	require.NoError(t, err)

	assert.Equal(t, 8080, cfg.HTTP.Port)
	assert.Equal(t, []string{"a@b", "c@d"}, cfg.Auth.Audiences, "a list arrives comma-separated")
	assert.NoError(t, cfg.Validate(), "a configuration from the environment alone should be usable")
}

func TestEnvOverridesFile(t *testing.T) {
	dir := t.TempDir()
	writeFile(t, filepath.Join(dir, "config.json"),
		`{"http":{"port":1},"db":{"connectionString":"fromfile"}}`)
	t.Chdir(dir)
	t.Setenv("CARDABASE_HTTP_PORT", "9090")

	cfg, err := Load("")
	require.NoError(t, err)

	assert.Equal(t, 9090, cfg.HTTP.Port, "the environment should win from the file")
	assert.Equal(t, "fromfile", cfg.DB.ConnectionString, "what the environment does not set stays as the file has it")
}

func TestMissingExplicitFileFails(t *testing.T) {
	_, err := Load("/nonexistent/config.json")

	assert.Error(t, err, "being pointed at a config file which is not there should fail")
}

func TestYamlAndEmptyDirOk(t *testing.T) {
	dir := t.TempDir()
	writeFile(t, filepath.Join(dir, "config.yaml"), "http:\n  port: 7000\n")
	t.Chdir(dir)

	cfg, err := Load("")
	require.NoError(t, err)

	assert.Equal(t, 7000, cfg.HTTP.Port)
}

func TestEnvFileOverridesEnvAndFile(t *testing.T) {
	dir := t.TempDir()
	secret := filepath.Join(dir, "client_secret")
	// the trailing newline is what an editor leaves behind, and it may not end
	// up in the secret.
	writeFile(t, secret, "from-file\n")
	writeFile(t, filepath.Join(dir, "config.json"), `{"auth":{"clientSecret":"from-config"}}`)
	t.Chdir(dir)
	t.Setenv("CARDABASE_AUTH_CLIENT_SECRET", "from-env")
	t.Setenv("CARDABASE_AUTH_CLIENT_SECRET_FILE", secret)

	cfg, err := Load("")
	require.NoError(t, err)

	assert.Equal(t, "from-file", cfg.Auth.ClientSecret)
}

func TestEnvFileTypedAndListValues(t *testing.T) {
	dir := t.TempDir()
	port := filepath.Join(dir, "port")
	audiences := filepath.Join(dir, "audiences")
	writeFile(t, port, "7654")
	writeFile(t, audiences, "a@b,c@d\n")
	t.Chdir(dir)
	t.Setenv("CARDABASE_HTTP_PORT_FILE", port)
	t.Setenv("CARDABASE_AUTH_AUDIENCES_FILE", audiences)

	cfg, err := Load("")
	require.NoError(t, err)

	assert.Equal(t, 7654, cfg.HTTP.Port, "a number read from a file should still be a number")
	assert.Equal(t, []string{"a@b", "c@d"}, cfg.Auth.Audiences)
}

func TestEnvFileMissingOrEmptyFails(t *testing.T) {
	t.Run("a file which is not there", func(t *testing.T) {
		t.Chdir(t.TempDir())
		t.Setenv("CARDABASE_DB_CONNECTION_STRING_FILE", "/nonexistent/secret")

		_, err := Load("")

		assert.Error(t, err)
	})

	t.Run("a secret which has not been filled in", func(t *testing.T) {
		dir := t.TempDir()
		empty := filepath.Join(dir, "secret")
		writeFile(t, empty, "\n")
		t.Chdir(dir)
		t.Setenv("CARDABASE_DB_CONNECTION_STRING_FILE", empty)

		_, err := Load("")

		assert.Error(t, err)
	})
}

func writeFile(t *testing.T, path string, content string) {
	t.Helper()

	require.NoError(t, os.WriteFile(path, []byte(content), 0o600))
}
