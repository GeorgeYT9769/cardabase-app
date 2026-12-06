package e2e

// The end-to-end tests drive the server the way a client does: server.Start
// brings the real thing up -- migrations, database pool, token verifier, routes -- against
// a postgres and an openid-connect provider the tests run themselves, and every
// request goes through the client ogen generates from the same openapi document
// the server is generated from.
//
// They all run in parallel against that one server, so a test only ever asserts
// on the cards it saved itself.

import (
	"context"
	"fmt"
	"io"
	"log/slog"
	"net"
	"os"
	"path/filepath"
	"runtime"
	"testing"
	"time"

	embeddedpostgres "github.com/fergusstrange/embedded-postgres"
	"github.com/wim07101993/cardabase-app/backend/internal/config"
	"github.com/wim07101993/cardabase-app/backend/internal/server"
	"github.com/wim07101993/cardabase-app/backend/test/e2e/helpers"
)

var (
	apiURL string
	idp    *helpers.FakeIDP
	// dbConnectionString reaches the database of the server, for what the api
	// does not show.
	dbConnectionString string
)

func TestMain(m *testing.M) {
	code, err := runTests(m)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	os.Exit(code)
}

// runTests brings up everything the server needs, starts it, runs the tests and
// tears it all down again. It is a separate function so the deferred cleanup
// still runs -- an os.Exit in TestMain would skip it and leave a postgres
// behind.
func runTests(m *testing.M) (int, error) {
	slog.SetDefault(slog.New(slog.NewTextHandler(io.Discard, nil)))

	postgresPort, err := freePort()
	if err != nil {
		return 0, fmt.Errorf("failed to find a free port for postgres: %w", err)
	}
	serverPort, err := freePort()
	if err != nil {
		return 0, fmt.Errorf("failed to find a free port for the server: %w", err)
	}

	dataDir, err := os.MkdirTemp("", "cardabase-e2e-")
	if err != nil {
		return 0, fmt.Errorf("failed to create a directory for postgres: %w", err)
	}
	defer func() { _ = os.RemoveAll(dataDir) }()

	// a real postgres, downloaded and cached in the home directory of the user
	// on the first run, so only that one needs the network.
	postgres := embeddedpostgres.NewDatabase(embeddedpostgres.DefaultConfig().
		Port(uint32(postgresPort)).
		RuntimePath(filepath.Join(dataDir, "postgres")).
		DataPath(filepath.Join(dataDir, "postgres", "data")).
		Logger(io.Discard))
	if err := postgres.Start(); err != nil {
		return 0, fmt.Errorf("failed to start postgres: %w", err)
	}
	defer func() { _ = postgres.Stop() }()

	idp, err = helpers.NewFakeIDP()
	if err != nil {
		return 0, fmt.Errorf("failed to start the identity provider: %w", err)
	}
	defer idp.Close()

	cfg := &config.Config{
		DB: config.DbConfig{ConnectionString: fmt.Sprintf(
			"user=postgres password=postgres host=localhost port=%d dbname=postgres sslmode=disable", postgresPort)},
		HTTP: config.HttpConfig{Port: serverPort},
		Auth: config.AuthConfig{
			Issuer:            idp.URL,
			Audiences:         []string{helpers.TestAudience},
			SigningAlgorithms: []string{"RS256"},
			ClientId:          helpers.TestClientID,
			ClientSecret:      helpers.TestClientSecret,
		},
	}

	// the migrations are looked up relative to the working directory, which for
	// the server is the directory they sit in. A test runs from its own package
	// directory, so it moves to that one first.
	if err := os.Chdir(backendDir()); err != nil {
		return 0, fmt.Errorf("failed to change to the backend directory: %w", err)
	}

	// server.Start runs the migrations and then serves until it cannot, which
	// is never during a test run. It is left running: the test binary exits
	// when the tests are done and takes it with it.
	failed := make(chan error, 1)
	go func() { failed <- server.Start(context.Background(), cfg) }()

	if err := waitForServer(serverPort, failed); err != nil {
		return 0, err
	}

	apiURL = fmt.Sprintf("http://127.0.0.1:%d", serverPort)
	dbConnectionString = cfg.DB.ConnectionString

	return m.Run(), nil
}

// waitForServer waits until the server accepts connections, or until it is
// clear that it never will.
func waitForServer(port int, failed <-chan error) error {
	address := fmt.Sprintf("127.0.0.1:%d", port)
	deadline := time.Now().Add(30 * time.Second)

	for time.Now().Before(deadline) {
		select {
		case err := <-failed:
			return fmt.Errorf("the server stopped while starting: %w", err)
		default:
		}

		conn, err := net.DialTimeout("tcp", address, time.Second)
		if err == nil {
			_ = conn.Close()
			return nil
		}

		time.Sleep(50 * time.Millisecond)
	}

	return fmt.Errorf("the server did not start listening on %s in time", address)
}

// backendDir is the backend directory of the repository, derived from the
// location of this file rather than from the working directory.
func backendDir() string {
	_, file, _, _ := runtime.Caller(0)
	return filepath.Join(filepath.Dir(file), "..", "..")
}

// freePort asks the kernel for a port nothing is listening on, so a test run
// does not collide with a postgres or a server which is already running.
func freePort() (int, error) {
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return 0, err
	}
	defer func() { _ = listener.Close() }()
	return listener.Addr().(*net.TCPAddr).Port, nil
}
