package e2e

import (
	"testing"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"github.com/wim07101993/cardabase-app/backend/internal/api"
	"github.com/wim07101993/cardabase-app/backend/test/e2e/helpers"
)

// The api does not show who created a card; the database records it.
func TestCreatedBy(t *testing.T) {
	t.Parallel()

	aliceSubject := "alice-" + uuid.NewString()
	alice := helpers.MustNewClient(t, apiURL, idp.JWT(t, func(claims map[string]any) {
		claims["sub"] = aliceSubject
	}))
	bobSubject := "bob-" + uuid.NewString()
	bob := helpers.MustNewClient(t, apiURL, idp.JWT(t, func(claims map[string]any) {
		claims["sub"] = bobSubject
	}))

	t.Run("the user who saves a new card created it", func(t *testing.T) {
		t.Parallel()

		id := uuid.New()
		card, err := api.MapAnyToMapJXRaw(map[string]any{"text": "alice's shop"})
		require.NoError(t, err)
		alice.MustSaveCard(t, id, card)

		assert.Equal(t, aliceSubject, mustGetCreatedBy(t, id))
	})

	t.Run("changing or deleting a card does not change who created it", func(t *testing.T) {
		t.Parallel()

		id := uuid.New()
		card, err := api.MapAnyToMapJXRaw(map[string]any{"text": "alice's shop"})
		require.NoError(t, err)
		alice.MustSaveCard(t, id, card)

		bob.MustSaveCard(t, id, card)
		assert.Equal(t, aliceSubject, mustGetCreatedBy(t, id), "after a change")

		bob.MustDeleteCard(t, id)
		assert.Equal(t, aliceSubject, mustGetCreatedBy(t, id), "after a deletion")
	})

	t.Run("deleting a card the server does not have records who deleted it", func(t *testing.T) {
		t.Parallel()

		id := uuid.New()
		bob.MustDeleteCard(t, id)

		assert.Equal(t, bobSubject, mustGetCreatedBy(t, id))
	})
}

func mustGetCreatedBy(t *testing.T, id uuid.UUID) string {
	t.Helper()

	conn, err := pgx.Connect(t.Context(), dbConnectionString)
	require.NoError(t, err, "failed to connect to the database")
	defer func() { _ = conn.Close(t.Context()) }()

	var createdBy string
	err = conn.QueryRow(t.Context(), `SELECT created_by FROM cards WHERE id = $1`, id.String()).Scan(&createdBy)
	require.NoError(t, err, "failed to read who created card %s", id)
	return createdBy
}
