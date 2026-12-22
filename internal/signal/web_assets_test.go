// SPDX-License-Identifier: CPAL-1.0
// OpenRemote original portions only. See THIRD_PARTY.md.
// The contents of this file are subject to the Common Public Attribution License Version
// 1.0 (the "License"); you may not use this file except in compliance with the License.
// You may obtain a copy of the License at https://opensource.org/license/CPAL-1.0. The
// License is based on the Mozilla Public License Version 1.1 but Sections 14 and 15 have
// been added to cover use of software over a computer network and provide for limited
// attribution for the Original Developer. In addition, Exhibit A has been modified to be
// consistent with Exhibit B.
// Software distributed under the License is distributed on an "AS IS" basis, WITHOUT
// WARRANTY OF ANY KIND, either express or implied. See the License for the specific
// language governing rights and limitations under the License.
// The Original Code is OpenRemote (original portions only).
// The Original Developer is not the Initial Developer and is __________. If left blank,
// the Original Developer is the Initial Developer.
// The Initial Developer of the Original Code is pepedd864. All portions of the code
// written by pepedd864 are Copyright (c) 2026 pepedd864. All Rights Reserved.
// Contributor ______________________.

package signal

import (
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestEmbeddedWebBundleAndAuthorizationPage(t *testing.T) {
	server := httptest.NewServer(NewServer(ServerConfig{}))
	defer server.Close()
	get := func(path string) (string, http.Header) {
		t.Helper()
		response, err := http.Get(server.URL + path)
		if err != nil {
			t.Fatal(err)
		}
		defer response.Body.Close()
		if response.StatusCode != http.StatusOK {
			t.Fatalf("%s: HTTP %d", path, response.StatusCode)
		}
		data, err := io.ReadAll(response.Body)
		if err != nil {
			t.Fatal(err)
		}
		return string(data), response.Header
	}
	index, headers := get("/")
	if !strings.Contains(index, "flutter-web-dir") || headers.Get("Cache-Control") != "no-store" {
		t.Fatal("missing placeholder page or cache policy")
	}
	get("/icon-192.png")
	authorize, _ := get("/authorize")
	if !strings.Contains(authorize, "authorize.js") {
		t.Fatal("standalone authorization page changed")
	}
	get("/authorize.js")
	get("/authorize.css")
}

func TestFlutterWebIsServedAtRoot(t *testing.T) {
	dir := t.TempDir()
	if err := os.WriteFile(filepath.Join(dir, "index.html"), []byte("flutter-fixture"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "main.dart.js"), []byte("fixture-script"), 0600); err != nil {
		t.Fatal(err)
	}
	broker := NewServer(ServerConfig{FlutterWebDirectory: dir})
	get := func(path string) *httptest.ResponseRecorder {
		t.Helper()
		rec := httptest.NewRecorder()
		broker.ServeHTTP(rec, httptest.NewRequest("GET", path, nil))
		return rec
	}
	root := get("/")
	if root.Code != 200 || root.Body.String() != "flutter-fixture" ||
		!strings.Contains(root.Header().Get("Content-Security-Policy"), "'wasm-unsafe-eval'") ||
		!strings.Contains(root.Header().Get("Content-Security-Policy"), "base-uri 'self'") {
		t.Fatal("Flutter app or policy missing at /")
	}
	if asset := get("/main.dart.js"); asset.Code != 200 || asset.Body.String() != "fixture-script" {
		t.Fatal("Flutter script unavailable")
	}
	authorize := get("/authorize")
	if !strings.Contains(authorize.Body.String(), "authorize.js") ||
		strings.Contains(authorize.Header().Get("Content-Security-Policy"), "'wasm-unsafe-eval'") ||
		!strings.Contains(authorize.Header().Get("Content-Security-Policy"), "base-uri 'none'") {
		t.Fatal("QR approval page or its strict policy changed")
	}
	if css := get("/authorize.css"); css.Code != 200 {
		t.Fatal("QR approval styles unavailable")
	}
	for _, old := range []string{"/app", "/app/"} {
		if redir := get(old); redir.Code != http.StatusPermanentRedirect || redir.Header().Get("Location") != "/" {
			t.Fatalf("%s does not redirect to /", old)
		}
	}
	off := httptest.NewRecorder()
	NewServer(ServerConfig{}).ServeHTTP(off, httptest.NewRequest("GET", "/app/", nil))
	if off.Code != http.StatusNotFound {
		t.Fatal("app route unexpectedly enabled")
	}
}
