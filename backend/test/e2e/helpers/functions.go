package helpers

import (
	"encoding/json"
	"testing"

	"github.com/stretchr/testify/require"
)

func MustMarshal(t *testing.T, v any) []byte {
	bs, err := json.Marshal(v)
	require.NoError(t, err)
	return bs
}
