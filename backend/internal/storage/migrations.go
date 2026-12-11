package storage

import (
	"database/sql"
	"fmt"

	"github.com/go-faster/errors"
	"github.com/golang-migrate/migrate/v4"
	"github.com/golang-migrate/migrate/v4/database/postgres"
	// registers the "file" source driver, which is what makes the
	// "file://db_migrations" url below resolvable. The database driver
	// ("postgres") is registered by the import above.
	_ "github.com/golang-migrate/migrate/v4/source/file"
)

func NewMigrationRunner(connectionString string) (*migrate.Migrate, error) {
	db, err := sql.Open("postgres", connectionString)
	if err != nil {
		return nil, fmt.Errorf("failed to open a database connection: %w", err)
	}

	driver, err := postgres.WithInstance(db, &postgres.Config{})
	if err != nil {
		return nil, fmt.Errorf("failed to initiate postgres driver: %w", errors.Join(err, db.Close()))
	}

	m, err := migrate.NewWithDatabaseInstance("file://db_migrations", "postgres", driver)
	if err != nil {
		return nil, fmt.Errorf("failed to create migration runner: %w", errors.Join(err, driver.Close()))
	}

	return m, nil
}
