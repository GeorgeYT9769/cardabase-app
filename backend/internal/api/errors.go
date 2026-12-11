package api

import (
	"context"
	"errors"
	"mime"
	"net/http"

	"github.com/ogen-go/ogen/ogenerrors"
	slogctx "github.com/veqryn/slog-context"
	"github.com/wim07101993/cardabase-app/backend/internal/logging"
)

var (
	ErrUnsupportedMediaType = NewProblemDetailsError(
		http.StatusUnsupportedMediaType,
		"content-type not supported",
	)
	ErrEndpointNotFound = NewProblemDetailsError(
		http.StatusNotFound,
		"no such endpoint",
	)
	ErrMethodNotAllowed = NewProblemDetailsError(
		http.StatusMethodNotAllowed,
		"method not allowed on this endpoint",
	)
	ErrRequestBodyTooLarge = NewProblemDetailsError(
		http.StatusRequestEntityTooLarge,
		"request body is larger than this server reads",
	)

	ErrReadRequestBody = NewProblemDetailsError(
		http.StatusInternalServerError,
		"failed to read request body",
	)
	ErrCardNotFound = NewProblemDetailsError(
		http.StatusNotFound,
		"no card found with the given id",
	)
	ErrGetCard = NewProblemDetailsError(
		http.StatusInternalServerError,
		"failed to get card",
	)
	ErrCardOutdated = NewProblemDetailsError(
		http.StatusConflict,
		"a more recent edit of the card was saved already",
	)
	ErrSaveCard = NewProblemDetailsError(
		http.StatusInternalServerError,
		"failed to save card",
	)
	ErrListCards = NewProblemDetailsError(
		http.StatusInternalServerError,
		"failed to get cards",
	)
	ErrDeleteCard = NewProblemDetailsError(
		http.StatusInternalServerError,
		"failed to delete card",
	)
	ErrNoUserInfo = NewProblemDetailsError(
		http.StatusInternalServerError,
		"no user info on an authenticated request",
	)
	ErrUnknown = NewProblemDetailsError(
		http.StatusInternalServerError,
		"an unknown error occurred",
	)
	ErrMalformedAuthorization = NewProblemDetailsError(
		http.StatusUnauthorized,
		"authorization header is malformed. Expected 'Bearer {token}'",
	)
	ErrTokenNotValid = NewProblemDetailsError(
		http.StatusUnauthorized,
		"token not valid",
	)
	ErrMissingRole = NewProblemDetailsError(
		http.StatusForbidden,
		"user does not have the role required to perform this action",
	)
	ErrIntrospectionFailed = NewProblemDetailsError(
		http.StatusInternalServerError,
		"failed to introspect token",
	)
	ErrUserInfoFailed = NewProblemDetailsError(
		http.StatusInternalServerError,
		"failed to get user info",
	)
)

func ErrorHandler(ctx context.Context, w http.ResponseWriter, req *http.Request, err error) {
	pderr := withInstance(ctx, requestErrToProblemDetails(req, err))

	pderr.Log(ctx)

	data, err := new(pderr.ProblemDetails(ctx)).MarshalJSON()
	if err != nil {
		slogctx.Error(ctx, "failed to marshal error response", slogctx.Err(err))
		http.Error(w, http.StatusText(http.StatusInternalServerError), http.StatusInternalServerError)
		return
	}

	w.Header().Set("Content-Type", "application/problem+json")
	w.WriteHeader(pderr.Status)
	if _, err = w.Write(data); err != nil {
		slogctx.Error(ctx, "failed to write error response", slogctx.Err(err))
	}
}

func requestErrToProblemDetails(req *http.Request, err error) ProblemDetailsError {
	var problemDetailsErr ProblemDetailsError
	if errors.As(err, &problemDetailsErr) {
		return problemDetailsErr
	}

	// LimitRequestBody makes reading past the limit fail. ogen reports that as
	// any other body it could not decode, which would be a 400.
	var maxBytesErr *http.MaxBytesError
	if errors.As(err, &maxBytesErr) {
		return ErrRequestBodyTooLarge.WithParent(err)
	}

	var decodeErr *ogenerrors.DecodeRequestError
	if errors.As(err, &decodeErr) && !hasParsableMediaType(req) {
		return ErrUnsupportedMediaType.WithParent(err)
	}

	var ogenErr ogenerrors.Error
	if errors.As(err, &ogenErr) {
		return ogenErrToProblemDetails(ogenErr)
	}

	return ErrUnknown.WithParent(err)
}

func errToProblemDetails(err error) ProblemDetailsError {
	var problemDetailsErr ProblemDetailsError
	if errors.As(err, &problemDetailsErr) {
		return problemDetailsErr
	}

	var ogenErr ogenerrors.Error
	if errors.As(err, &ogenErr) {
		return ogenErrToProblemDetails(ogenErr)
	}

	return ErrUnknown.WithParent(err)
}

func ogenErrToProblemDetails(err ogenerrors.Error) ProblemDetailsError {
	status := ogenerrors.ErrorCode(err)
	if status < http.StatusInternalServerError {
		return NewProblemDetailsError(status, err.Error()).WithParent(err)
	}

	return ErrUnknown.WithParent(err)
}

func hasParsableMediaType(req *http.Request) bool {
	_, _, err := mime.ParseMediaType(req.Header.Get("Content-Type"))
	return err == nil
}

func withInstance(ctx context.Context, pderr ProblemDetailsError) ProblemDetailsError {
	correlationId, ok := logging.CorrelationIdFromContext(ctx)
	if !ok {
		return pderr
	}
	pderr.Instance = "urn:uuid:" + correlationId
	return pderr
}

func NotFound(w http.ResponseWriter, req *http.Request) {
	ErrorHandler(req.Context(), w, req, ErrEndpointNotFound)
}

func MethodNotAllowed(w http.ResponseWriter, req *http.Request, allowed string) {
	w.Header().Set("Allow", allowed)
	ErrorHandler(req.Context(), w, req, ErrMethodNotAllowed)
}
