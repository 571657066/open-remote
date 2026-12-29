package signal

import (
	"context"
	"encoding/json"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func serveStatusAsFnOSAdmin(h http.Handler, req *http.Request) *httptest.ResponseRecorder {
	ctx := context.WithValue(req.Context(), gatewayUnixContextKey{}, true)
	req = req.WithContext(ctx)
	req.Header.Set("X-Trim-Isadmin", "true")
	req.Header.Set("X-Trim-Userid", "1000")
	req.Header.Set("X-Trim-Username", "admin")
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func TestServerStatusRoutesAndRecords(t *testing.T) {
	dir := t.TempDir()
	store, err := OpenAccounts(filepath.Join(dir, "accounts"))
	if err != nil {
		t.Fatal(err)
	}

	// Seed events.jsonl directly with known events.
	f, err := os.Create(store.auditPath())
	if err != nil {
		t.Fatal(err)
	}
	now := time.Now().Unix()
	for i := 0; i < 25; i++ {
		e := AuditEvent{Time: now - int64(50-2*i), Type: "session_start", User: "u@example.com", Device: "dev1", Detail: "account · control"}
		b, _ := json.Marshal(e)
		f.Write(append(b, '\n'))
		e.Type = "session_end"
		e.Duration = 65
		e.Reason = "local_close"
		b, _ = json.Marshal(e)
		f.Write(append(b, '\n'))
	}
	b, _ := json.Marshal(AuditEvent{Time: now, Type: "login", User: "u@example.com", IP: "1.2.3.4"})
	f.Write(append(b, '\n'))
	f.Close()

	h := NewServer(ServerConfig{StatusPage: true, Accounts: store, StatusVersion: "test-2.1.0"})

	for _, path := range []string{"/", "/server-status", "/server-status/"} {
		rec := serveStatusAsFnOSAdmin(h, httptest.NewRequest("GET", path, nil))
		if rec.Code != 200 || !strings.Contains(rec.Body.String(), "OpenRemote 服务状态") {
			t.Fatalf("%s: code=%d body=%.120s", path, rec.Code, rec.Body.String())
		}
		if csp := rec.Header().Get("Content-Security-Policy"); !strings.Contains(csp, "frame-ancestors 'self'") {
			t.Fatalf("%s: unexpected CSP %s", path, csp)
		}
	}

	// Overview JSON.
	rec := serveStatusAsFnOSAdmin(h, httptest.NewRequest("GET", "/server-status/api/overview", nil))
	if rec.Code != 200 {
		t.Fatalf("overview code=%d body=%s", rec.Code, rec.Body.String())
	}
	var ov map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &ov); err != nil || ov["ok"] != true || ov["version"] != "test-2.1.0" {
		t.Fatalf("overview payload=%v err=%v", ov, err)
	}

	// Session filter merges session_start + session_end (50 total).
	rec = serveStatusAsFnOSAdmin(h, httptest.NewRequest("GET", "/server-status/api/records?filter=session&offset=0&limit=30", nil))
	var page struct {
		Total  int                `json:"total"`
		Events []statusRecordJSON `json:"events"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &page); err != nil || page.Total != 50 || len(page.Events) != 30 {
		t.Fatalf("session page total=%d len=%d err=%v body=%s", page.Total, len(page.Events), err, rec.Body.String())
	}

	// Second page has remaining 20 events.
	rec = serveStatusAsFnOSAdmin(h, httptest.NewRequest("GET", "/server-status/api/records?filter=session&offset=30&limit=30", nil))
	page = struct {
		Total  int                `json:"total"`
		Events []statusRecordJSON `json:"events"`
	}{}
	if err := json.Unmarshal(rec.Body.Bytes(), &page); err != nil || page.Total != 50 || len(page.Events) != 20 {
		t.Fatalf("page 2 total=%d len=%d err=%v", page.Total, len(page.Events), err)
	}

	// Login filter returns only login events.
	rec = serveStatusAsFnOSAdmin(h, httptest.NewRequest("GET", "/server-status/api/records?filter=login", nil))
	page = struct {
		Total  int                `json:"total"`
		Events []statusRecordJSON `json:"events"`
	}{}
	if err := json.Unmarshal(rec.Body.Bytes(), &page); err != nil || page.Total != 1 || len(page.Events) != 1 || page.Events[0].TypeLabel != "登录成功" {
		t.Fatalf("login filter total=%d err=%v", page.Total, err)
	}
}

func TestServerLogManagerSwitchAndNonBlocking(t *testing.T) {
	tmp := t.TempDir()
	m := newServerLogManager(filepath.Join(tmp, "settings.json"), filepath.Join(tmp, "logs-default"))
	go m.run()
	defer m.close()

	deadline := time.Now().Add(2 * time.Second)
	for m.currentDir() == "" && time.Now().Before(deadline) {
		time.Sleep(20 * time.Millisecond)
	}
	if m.currentDir() == "" {
		t.Fatal("default log dir not initialized")
	}
	_, _ = m.Write([]byte("hello startup log\n"))
	m.commands <- logCommand{kind: cmdAuditEvent, event: AuditEvent{Type: "session_start", Time: time.Now().Unix(), User: "u@x.com"}}

	target := filepath.Join(tmp, "custom-nas-log")
	if err := m.switchDir(target, target); err != nil {
		t.Fatalf("switchDir failed: %v", err)
	}
	_, _ = m.Write([]byte("after switch log\n"))

	// Flood beyond channel capacity from non-blocking path: must not block.
	done := make(chan struct{})
	go func() {
		for i := 0; i < 10000; i++ {
			_, _ = m.Write([]byte("flood\n"))
			notifyStatusAuditSafe(m)
		}
		close(done)
	}()
	select {
	case <-done:
	case <-time.After(2 * time.Second):
		t.Fatal("non-blocking write blocked on full queue")
	}

	time.Sleep(150 * time.Millisecond)
	b, err := os.ReadFile(filepath.Join(target, "server.log"))
	if err != nil || !strings.Contains(string(b), "after switch log") {
		t.Fatalf("server.log content=%q err=%v", string(b), err)
	}
	cb, err := os.ReadFile(filepath.Join(target, "connections.log"))
	if err != nil {
		t.Fatalf("connections.log missing: %v", err)
	}
	_ = cb

	// Reject system directories.
	if _, _, err := resolveNASPath("/etc/nginx"); err == nil {
		t.Fatal("system directory should be rejected")
	}
	if c, d, err := resolveNASPath("/data/logs"); err != nil || c != "/data/logs" || d != "/data/logs" {
		t.Fatalf("resolve /data/logs => %s %s %v", c, d, err)
	}
}

func notifyStatusAuditSafe(m *serverLogManager) {
	select {
	case m.commands <- logCommand{kind: cmdAuditEvent, event: AuditEvent{Type: "login", Time: time.Now().Unix()}}:
	default:
	}
}

func TestServerStatusBrowseAndMkdir(t *testing.T) {
	tmp := t.TempDir()
	p, err := createSubdirChecked(tmp, "/data", "openremote-logs")
	if err != nil || p != "/data/openremote-logs" {
		t.Fatalf("mkdir ok path=%s err=%v", p, err)
	}
	st, err := os.Stat(filepath.Join(tmp, "openremote-logs"))
	if err != nil || !st.IsDir() {
		t.Fatalf("created dir missing: %v", err)
	}
	for _, bad := range []string{"", "../evil", "a/b", "a\\b", "a\b", ".hidden", "a\nb"} {
		if _, err := createSubdirChecked(tmp, "/data", bad); err == nil {
			t.Fatalf("name %q should be rejected", bad)
		}
	}

	h := NewServer(ServerConfig{StatusPage: true})
	rec := serveStatusAsFnOSAdmin(h, httptest.NewRequest("GET", "/server-status/api/browse?path=/nonexistent-path-xyz", nil))
	if rec.Code != 400 && rec.Code != 200 {
		t.Fatalf("browse invalid path returned %d", rec.Code)
	}

	// Verify mkdir endpoint rejects illegal folder names with HTTP 400.
	rec = serveStatusAsFnOSAdmin(h, httptest.NewRequest("POST", "/server-status/api/mkdir", strings.NewReader(`{"parent":"/data","name":"../evil"}`)))
	if rec.Code != 400 {
		t.Fatalf("illegal mkdir name returned %d body=%s", rec.Code, rec.Body.String())
	}
}

type stubAddrConn struct {
	net.Conn
	local net.Addr
}

func (c stubAddrConn) LocalAddr() net.Addr { return c.local }

func TestServerStatusFnOSAdminOnly(t *testing.T) {
	h := NewServer(ServerConfig{StatusPage: true})
	unixCtx := func() context.Context {
		return GatewayConnContext(context.Background(), stubAddrConn{local: &net.UnixAddr{Name: "/tmp/app.sock"}})
	}
	tcpCtx := func() context.Context {
		return GatewayConnContext(context.Background(), stubAddrConn{local: &net.TCPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 8080}})
	}

	for _, p := range []string{"/", "/server-status", "/server-status/api/overview", "/server-status/api/records"} {
		// Non-admin user through gateway -> 404
		req := httptest.NewRequest("GET", p, nil).WithContext(unixCtx())
		req.Header.Set("X-Trim-Isadmin", "false")
		req.Header.Set("X-Trim-Userid", "1001")
		rec := httptest.NewRecorder()
		req = httptest.NewRequest("GET", p, nil).WithContext(unixCtx())
		req.Header.Set("X-Trim-Isadmin", "false")
		req.Header.Set("X-Trim-Userid", "1001")
		h.ServeHTTP(rec, req)
		if rec.Code != 404 {
			t.Fatalf("non-admin %s returned %d, want 404", p, rec.Code)
		}

		// Missing identity headers -> 404
		rec = httptest.NewRecorder()
		h.ServeHTTP(rec, httptest.NewRequest("GET", p, nil).WithContext(unixCtx()))
		if rec.Code != 404 {
			t.Fatalf("no-header %s returned %d, want 404", p, rec.Code)
		}

		// Spoofed admin header arriving over TCP (not gateway socket) -> 404
		req = httptest.NewRequest("GET", p, nil).WithContext(tcpCtx())
		req.Header.Set("X-Trim-Isadmin", "true")
		req.Header.Set("X-Trim-Userid", "1000")
		rec = httptest.NewRecorder()
		h.ServeHTTP(rec, req)
		if rec.Code != 404 {
			t.Fatalf("spoofed tcp %s returned %d, want 404", p, rec.Code)
		}

		// Real fnOS admin via gateway socket -> 200
		rec = serveStatusAsFnOSAdmin(h, httptest.NewRequest("GET", p, nil))
		if rec.Code != 200 {
			t.Fatalf("admin %s returned %d body=%s, want 200", p, rec.Code, rec.Body.String())
		}
	}

	// Admin-only write endpoints are also blocked for non-admin users.
	rec := httptest.NewRecorder()
	req := httptest.NewRequest("POST", "/server-status/api/log-dir", strings.NewReader(`{"path":"/data"}`)).WithContext(unixCtx())
	req.Header.Set("X-Trim-Isadmin", "false")
	req.Header.Set("X-Trim-Userid", "1001")
	h.ServeHTTP(rec, req)
	if rec.Code != 404 {
		t.Fatalf("non-admin log-dir change returned %d, want 404", rec.Code)
	}

	// Signaling / health / API routes are not affected by admin gate.
	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest("GET", "/healthz", nil))
	if rec.Code != 200 {
		t.Fatalf("healthz returned %d, want 200", rec.Code)
	}
}
