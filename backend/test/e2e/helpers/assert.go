package helpers

import (
	"testing"

	"github.com/stretchr/testify/assert"
)

func AssertField(t *testing.T, m map[string]any, key string, value any) bool {
	if !assert.Contains(t, m, key) {
		return false
	}
	v := m[key]
	return assert.Equal(t, value, v)
}
