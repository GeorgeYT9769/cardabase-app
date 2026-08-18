package api

import (
	"encoding/json"
	"net/http"

	"github.com/go-faster/jx"
)

func MapJXRawToMapAny(in map[string]jx.Raw) (map[string]any, error) {
	m := make(map[string]any, len(in))
	for k, v := range in {
		var a any
		err := json.Unmarshal(v, &a)
		if err != nil {
			return nil, NewProblemDetailsError(http.StatusBadRequest, "failed to parse json body").WithParent(err)
		}
		m[k] = a
	}
	return m, nil
}

func MapAnyToMapJXRaw(in map[string]any) (map[string]jx.Raw, error) {
	m := make(map[string]jx.Raw, len(in))
	for k, a := range in {
		v, err := json.Marshal(a)
		if err != nil {
			return nil, NewProblemDetailsError(http.StatusInternalServerError, "failed to marshal card").WithParent(err)
		}
		m[k] = v
	}
	return m, nil
}
