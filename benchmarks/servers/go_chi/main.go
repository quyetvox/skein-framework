package main

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"strings"
	"time"

	"github.com/go-chi/chi/v5"
	"golang.org/x/crypto/pbkdf2"
)

const (
	maxBodyBytes      = 1024 * 1024
	defaultIterations = 20000
	maxIterations     = 200000
)

func setSecurityHeaders(w http.ResponseWriter) {
	h := w.Header()
	h.Set("content-type", "application/json; charset=utf-8")
	h.Set("x-content-type-options", "nosniff")
	h.Set("x-frame-options", "DENY")
	h.Set("referrer-policy", "no-referrer")
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	setSecurityHeaders(w)
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func writeError(w http.ResponseWriter, status int, detail string) {
	writeJSON(w, status, map[string]any{"status": status, "detail": detail})
}

func readBoundedJSON(w http.ResponseWriter, r *http.Request, dst any) bool {
	r.Body = http.MaxBytesReader(w, r.Body, maxBodyBytes)
	raw, err := io.ReadAll(r.Body)
	if err != nil {
		if strings.Contains(err.Error(), "too large") {
			writeError(w, http.StatusRequestEntityTooLarge, "Request body exceeds limit.")
		} else {
			writeError(w, http.StatusBadRequest, "Failed to read request body.")
		}
		return false
	}
	if err := json.Unmarshal(raw, dst); err != nil {
		writeError(w, http.StatusBadRequest, "Invalid JSON body.")
		return false
	}
	return true
}

func main() {
	port := os.Getenv("PORT")
	if port == "" {
		port = "8080"
	}

	r := chi.NewRouter()
	r.Use(func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
			defer func() {
				if rec := recover(); rec != nil {
					writeError(w, http.StatusInternalServerError, "Internal server error.")
				}
			}()
			next.ServeHTTP(w, req)
		})
	})

	r.Get("/healthz", func(w http.ResponseWriter, _ *http.Request) {
		writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
	})

	r.Get("/v1/items/{id}", func(w http.ResponseWriter, req *http.Request) {
		id := strings.TrimSpace(chi.URLParam(req, "id"))
		if id == "" {
			writeError(w, http.StatusBadRequest, "Invalid item id.")
			return
		}
		if req.URL.Query().Get("verbose") == "true" {
			writeJSON(w, http.StatusOK, map[string]any{
				"id":         id,
				"name":       "item-" + id,
				"priceCents": 1999,
				"inStock":    true,
				"tags":       []string{"backend", "benchmark", "go"},
			})
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{
			"id":   id,
			"name": "item-" + id,
		})
	})

	r.Post("/v1/orders", func(w http.ResponseWriter, req *http.Request) {
		var body struct {
			CustomerID string `json:"customerId"`
			SKU        string `json:"sku"`
			Quantity   *int   `json:"quantity"`
		}
		if !readBoundedJSON(w, req, &body) {
			return
		}
		cid := strings.TrimSpace(body.CustomerID)
		sku := strings.TrimSpace(body.SKU)
		errs := map[string][]string{}
		if cid == "" || len(cid) > 64 {
			errs["customerId"] = []string{"must be 1..64 characters"}
		}
		if sku == "" || len(sku) > 64 {
			errs["sku"] = []string{"must be 1..64 characters"}
		}
		if body.Quantity == nil || *body.Quantity < 1 || *body.Quantity > 1000 {
			errs["quantity"] = []string{"must be an integer in [1, 1000]"}
		}
		if len(errs) > 0 {
			writeJSON(w, http.StatusBadRequest, map[string]any{"status": 400, "errors": errs})
			return
		}
		qty := *body.Quantity
		writeJSON(w, http.StatusCreated, map[string]any{
			"orderId":    "ord-" + cid + "-" + sku,
			"customerId": cid,
			"sku":        sku,
			"quantity":   qty,
			"totalCents": qty * 1999,
			"status":     "created",
		})
	})

	r.Post("/v1/hash", func(w http.ResponseWriter, req *http.Request) {
		var body struct {
			Password   string `json:"password"`
			Salt       string `json:"salt"`
			Iterations int    `json:"iterations"`
		}
		if !readBoundedJSON(w, req, &body) {
			return
		}
		if body.Password == "" || body.Salt == "" {
			writeError(w, http.StatusBadRequest, "password and salt are required.")
			return
		}
		iters := body.Iterations
		if iters == 0 {
			iters = defaultIterations
		}
		if iters < 1 || iters > maxIterations {
			writeError(w, http.StatusBadRequest, "iterations out of range.")
			return
		}
		dk := pbkdf2.Key([]byte(body.Password), []byte(body.Salt), iters, 32, sha256.New)
		writeJSON(w, http.StatusOK, map[string]any{
			"algorithm":  "pbkdf2-sha256",
			"hex":        hex.EncodeToString(dk),
			"iterations": iters,
		})
	})

	srv := &http.Server{
		Addr:              "127.0.0.1:" + port,
		Handler:           r,
		ReadHeaderTimeout: 15 * time.Second,
		ReadTimeout:       15 * time.Second,
		WriteTimeout:      30 * time.Second,
		IdleTimeout:       120 * time.Second,
	}
	fmt.Printf("go-chi listening on http://%s\n", srv.Addr)
	if err := srv.ListenAndServe(); err != nil && err != http.ErrServerClosed {
		os.Exit(1)
	}
}
