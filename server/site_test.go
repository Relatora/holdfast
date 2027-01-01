package main

import (
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
)

func TestTheSiteAndTheAppInIt(t *testing.T) {
	root := t.TempDir()
	dir := filepath.Join(root, "dist")
	for name, text := range map[string]string{
		"dist/index.html": "site", "dist/app/index.html": "app", "dist/app/main.dart.mjs": "code", "dist/app/main.dart.wasm": "wasm",
		"secret.txt": "secret",
	} {
		file := filepath.Join(root, name)
		if err := os.MkdirAll(filepath.Dir(file), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(file, []byte(text), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	routes := (&Server{store: NewMemoryStore(), regionsDir: root, siteDir: dir}).Routes()
	for _, c := range []struct {
		path     string
		code     int
		body     string
		kind     string
		isolated string
	}{
		{"/", 200, "site", "text/html; charset=utf-8", ""},
		{"/app/", 200, "app", "text/html; charset=utf-8", "same-origin"},
		{"/app/main.dart.mjs", 200, "code", "text/javascript; charset=utf-8", "same-origin"},
		{"/app/main.dart.wasm", 200, "wasm", "application/wasm", "same-origin"},
		{"/app", 301, "", "", ""},
		{"/nothing", 404, "", "", ""},
		{"/..%2fsecret.txt", 404, "", "", ""},
		{"/app/..%5c..%5c..%5csecret.txt", 404, "", "", ""},
		{"/healthz", 200, "ok", "", ""},
	} {
		w := httptest.NewRecorder()
		routes.ServeHTTP(w, httptest.NewRequest("GET", c.path, nil))
		if w.Code != c.code || c.body != "" && w.Body.String() != c.body {
			t.Errorf("%s: %d %q", c.path, w.Code, w.Body)
		}
		if got := w.Header().Get("Content-Type"); c.kind != "" && got != c.kind {
			t.Errorf("%s is called %q", c.path, got)
		}
		if got := w.Header().Get("Cross-Origin-Opener-Policy"); got != c.isolated {
			t.Errorf("%s: opener policy %q", c.path, got)
		}
	}
}
