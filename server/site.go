package main

import (
	"net/http"
	"os"
	"path"
	"path/filepath"
	"strings"
)

// siteTypes are said outright: what Windows has in its registry for them can be
// anything, and a browser runs no script that is called text.
var siteTypes = map[string]string{
	".html": "text/html; charset=utf-8", ".js": "text/javascript; charset=utf-8", ".mjs": "text/javascript; charset=utf-8",
	".css": "text/css; charset=utf-8", ".json": "application/json", ".wasm": "application/wasm",
	".svg": "image/svg+xml", ".woff2": "font/woff2",
}

// site serves the website in dir, with the app in the browser under /app/, as
// tool/build_web.sh makes them. For trying them out and for a server of your
// own; the public ones come from a network of servers closer to everybody.
func site(dir string) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		name := path.Clean("/" + r.URL.Path)
		// No path leads out of dir, also not with the other slash on Windows.
		if inside := filepath.FromSlash(name[1:]); inside != "" && !filepath.IsLocal(inside) {
			http.NotFound(w, r)
			return
		}
		file := filepath.Join(dir, filepath.FromSlash(name))
		if info, err := os.Stat(file); err == nil && info.IsDir() {
			if !strings.HasSuffix(r.URL.Path, "/") {
				http.Redirect(w, r, name+"/", http.StatusMovedPermanently)
				return
			}
			file = filepath.Join(file, "index.html")
		}
		opened, err := os.Open(file)
		if err != nil {
			http.NotFound(w, r)
			return
		}
		defer opened.Close()
		info, err := opened.Stat()
		if err != nil || info.IsDir() {
			http.NotFound(w, r)
			return
		}
		h := w.Header()
		if kind, ok := siteTypes[strings.ToLower(filepath.Ext(file))]; ok {
			h.Set("Content-Type", kind)
		}
		// Asked for again each time, and sent again only when it has changed.
		h.Set("Cache-Control", "no-cache")
		h.Set("X-Content-Type-Options", "nosniff")
		if name == "/app" || strings.HasPrefix(name, "/app/") {
			// With these a browser lets the app draw on a second thread.
			h.Set("Cross-Origin-Opener-Policy", "same-origin")
			h.Set("Cross-Origin-Embedder-Policy", "require-corp")
		}
		http.ServeContent(w, r, file, info.ModTime(), opened)
	})
}
