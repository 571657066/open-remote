// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package signal

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"path"
	"path/filepath"
	"slices"
	"sort"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"
	"unicode"
)

var statusZone = time.FixedZone("CST", 8*3600)

// Status NAS paths under /data are already bind-mounted to the package data
// directory on the NAS. Other NAS paths (for example /vol1/...) are reached via
// the host root bind-mounted at /host when present.
type statusSettings struct {
	NASPath       string `json:"nasPath"`
	ContainerPath string `json:"containerPath"`
}

type statusFileSizes struct {
	ServerLog      int64 `json:"serverLog"`
	ConnectionsLog int64 `json:"connectionsLog"`
}

type logCmdKind int

const (
	cmdLogLine logCmdKind = iota + 1
	cmdAuditEvent
	cmdSwitchDir
	cmdCloseLogs
)

type logCommand struct {
	kind  logCmdKind
	line  string
	event AuditEvent
	dir   string
	nas   string
	done  chan error
}

// serverLogManager owns log file handles on a single background goroutine.
// Callers only push into a bounded channel with a non-blocking select, so slow
// or full disks can never delay a remote-control connection.
type serverLogManager struct {
	settingsPath string
	defaultDir   string
	commands     chan logCommand
	dropped      atomic.Uint64

	// Read by status handlers; only written by the background goroutine via
	// atomic values to keep lock-free reads race-free.
	dir     atomic.Pointer[string]
	nas     atomic.Pointer[string]
	started time.Time

	mu          sync.Mutex
	recordCache map[string]recordCacheEntry
}

type recordCacheEntry struct {
	at     time.Time
	result []byte
}

var (
	serverLogOnce sync.Once
	serverLogMgr  *serverLogManager
)

// StartStatusFileLog starts the background log writer once and tees standard
// library log output to server.log in addition to stderr (Docker logs).
func StartStatusFileLog(settingsPath, defaultDir string) {
	serverLogOnce.Do(func() {
		m := newServerLogManager(settingsPath, defaultDir)
		serverLogMgr = m
		log.SetOutput(io.MultiWriter(os.Stderr, m))
		go m.run()
	})
}

func newServerLogManager(settingsPath, defaultDir string) *serverLogManager {
	m := &serverLogManager{
		settingsPath: settingsPath,
		defaultDir:   defaultDir,
		commands:     make(chan logCommand, 2048),
		started:      time.Now(),
		recordCache:  make(map[string]recordCacheEntry),
	}
	m.setCurrent("", "")
	return m
}

func (m *serverLogManager) setCurrent(containerDir, nasDir string) {
	d := containerDir
	n := nasDir
	m.dir.Store(&d)
	m.nas.Store(&n)
}

func (m *serverLogManager) currentDir() string {
	if p := m.dir.Load(); p != nil {
		return *p
	}
	return ""
}

func (m *serverLogManager) currentNAS() string {
	if p := m.nas.Load(); p != nil {
		return *p
	}
	return ""
}

// Write implements io.Writer for log.SetOutput. Never blocks and never errors.
func (m *serverLogManager) Write(p []byte) (int, error) {
	if len(p) == 0 {
		return 0, nil
	}
	cp := string(p)
	select {
	case m.commands <- logCommand{kind: cmdLogLine, line: cp}:
	default:
		m.dropped.Add(1)
	}
	return len(p), nil
}

func notifyStatusAudit(e AuditEvent) {
	m := serverLogMgr
	if m == nil {
		return
	}
	select {
	case m.commands <- logCommand{kind: cmdAuditEvent, event: e}:
	default:
		m.dropped.Add(1)
	}
}

func (m *serverLogManager) close() {
	done := make(chan error, 1)
	select {
	case m.commands <- logCommand{kind: cmdCloseLogs, done: done}:
	case <-time.After(2 * time.Second):
		return
	}
	select {
	case <-done:
	case <-time.After(3 * time.Second):
	}
}

func (m *serverLogManager) switchDir(containerDir, nasDir string) error {
	done := make(chan error, 1)
	select {
	case m.commands <- logCommand{kind: cmdSwitchDir, dir: containerDir, nas: nasDir, done: done}:
	case <-time.After(5 * time.Second):
		return errors.New("日志服务繁忙，请稍后再试")
	}
	select {
	case err := <-done:
		return err
	case <-time.After(10 * time.Second):
		return errors.New("切换日志目录超时，目录可能不可写")
	}
}

func (m *serverLogManager) run() {
	var logFile, connFile *os.File
	var logSize, connSize int64

	openPair := func(dir string) (*os.File, *os.File, int64, int64, error) {
		if strings.TrimSpace(dir) == "" {
			return nil, nil, 0, 0, errors.New("日志目录为空")
		}
		if err := os.MkdirAll(dir, 0o750); err != nil {
			return nil, nil, 0, 0, err
		}
		probe := filepath.Join(dir, ".write-test")
		if err := os.WriteFile(probe, []byte("ok"), 0o640); err != nil {
			return nil, nil, 0, 0, errors.New("目录不可写（请检查权限或路径）")
		}
		_ = os.Remove(probe)
		lf, err := os.OpenFile(filepath.Join(dir, "server.log"), os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o640)
		if err != nil {
			return nil, nil, 0, 0, err
		}
		cf, err := os.OpenFile(filepath.Join(dir, "connections.log"), os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o640)
		if err != nil {
			_ = lf.Close()
			return nil, nil, 0, 0, err
		}
		var ls, cs int64
		if st, err := lf.Stat(); err == nil {
			ls = st.Size()
		}
		if st, err := cf.Stat(); err == nil {
			cs = st.Size()
		}
		return lf, cf, ls, cs, nil
	}

	// Initial directory: saved setting first, otherwise default.
	initContainer, initNAS := "", ""
	if m.settingsPath != "" {
		if raw, err := os.ReadFile(m.settingsPath); err == nil {
			var st statusSettings
			if json.Unmarshal(raw, &st) == nil && st.ContainerPath != "" {
				lf, cf, ls, cs, err := openPair(st.ContainerPath)
				if err == nil {
					logFile, connFile, logSize, connSize = lf, cf, ls, cs
					initContainer, initNAS = st.ContainerPath, st.NASPath
				}
			}
		}
	}
	if logFile == nil && m.defaultDir != "" {
		lf, cf, ls, cs, err := openPair(m.defaultDir)
		if err == nil {
			logFile, connFile, logSize, connSize = lf, cf, ls, cs
			initContainer, initNAS = m.defaultDir, m.defaultDir
		}
	}
	m.setCurrent(initContainer, initNAS)
	if logFile != nil {
		line := fmt.Sprintf("%s OpenRemote 服务状态日志已启动，当前日志目录: %s\n", time.Now().In(statusZone).Format("2006-01-02 15:04:05"), initContainer)
		n, _ := logFile.Write([]byte(line))
		logSize += int64(n)
	}

	rotate := func(f **os.File, fileSize *int64, name string) {
		if *fileSize < 10<<20 {
			return
		}
		target := (*f).Name()
		_ = (*f).Close()
		_ = os.Rename(target, filepath.Join(filepath.Dir(target), name+".1"))
		nf, err := os.OpenFile(target, os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0o640)
		if err == nil {
			*f = nf
			*fileSize = 0
		} else {
			*f = nil
		}
	}

	for cmd := range m.commands {
		switch cmd.kind {
		case cmdLogLine:
			if logFile == nil {
				continue
			}
			rotate(&logFile, &logSize, "server.log")
			if logFile != nil {
				n, _ := logFile.Write([]byte(cmd.line))
				logSize += int64(n)
			}
		case cmdAuditEvent:
			if connFile == nil {
				continue
			}
			line := formatAuditLogLine(cmd.event) + "\n"
			rotate(&connFile, &connSize, "connections.log")
			if connFile != nil {
				n, _ := connFile.Write([]byte(line))
				connSize += int64(n)
			}
		case cmdSwitchDir:
			lf, cf, ls, cs, err := openPair(cmd.dir)
			if err != nil {
				cmd.done <- err
				continue
			}
			oldL, oldC := logFile, connFile
			logFile, connFile, logSize, connSize = lf, cf, ls, cs
			st := statusSettings{NASPath: cmd.nas, ContainerPath: cmd.dir}
			if m.settingsPath != "" {
				if b, err := json.Marshal(st); err == nil {
					tmp := m.settingsPath + ".tmp"
					if os.WriteFile(tmp, b, 0o640) == nil {
						_ = os.Rename(tmp, m.settingsPath)
					}
				}
			}
			now := time.Now().In(statusZone).Format("2006-01-02 15:04:05")
			if logFile != nil {
				n, _ := logFile.Write([]byte(fmt.Sprintf("%s 日志目录已切换为 %s（NAS 路径 %s）\n", now, cmd.dir, cmd.nas)))
				logSize += int64(n)
			}
			if connFile != nil {
				n, _ := connFile.Write([]byte(now + " 日志目录已切换，后续连接记录写入此文件\n"))
				connSize += int64(n)
			}
			if oldL != nil {
				_ = oldL.Close()
			}
			if oldC != nil {
				_ = oldC.Close()
			}
			d := cmd.dir
			nas := cmd.nas
			m.dir.Store(&d)
			m.nas.Store(&nas)
			cmd.done <- nil
		case cmdCloseLogs:
			if logFile != nil {
				_ = logFile.Close()
				logFile = nil
			}
			if connFile != nil {
				_ = connFile.Close()
				connFile = nil
			}
			m.setCurrent("", "")
			cmd.done <- nil
		}
	}
}

func formatAuditLogLine(e AuditEvent) string {
	ts := time.Unix(e.Time, 0).In(statusZone).Format("2006-01-02 15:04:05")
	label := auditTypeLabel(e.Type)
	parts := []string{ts, "[" + label + "]"}
	if e.User != "" {
		parts = append(parts, "被控账号="+e.User)
	}
	if e.Actor != "" && e.Actor != e.User {
		parts = append(parts, "操作/主控="+e.Actor)
	}
	if e.Device != "" {
		parts = append(parts, "设备="+e.Device)
	}
	if e.ViewerIP != "" {
		parts = append(parts, "主控IP="+e.ViewerIP)
	}
	if e.HostIP != "" {
		parts = append(parts, "被控IP="+e.HostIP)
	}
	if e.IP != "" && e.ViewerIP == "" {
		parts = append(parts, "来源IP="+e.IP)
	}
	if e.Type == "session_end" && e.Duration > 0 {
		parts = append(parts, "时长="+formatDurationSec(e.Duration))
	}
	if extra := humanAuditDetail(e); extra != "" {
		parts = append(parts, extra)
	}
	return strings.Join(parts, " ")
}

func auditTypeLabel(t string) string {
	switch t {
	case "session_start":
		return "开始远控"
	case "session_end":
		return "结束远控"
	case "login":
		return "登录成功"
	case "login_failed":
		return "登录失败"
	case "register":
		return "注册账号"
	case "password_reset":
		return "重置密码"
	case "account_locked":
		return "账号锁定"
	case "device_bind":
		return "绑定设备"
	case "device_remove":
		return "移除设备"
	case "admin_end_session":
		return "管理员断开"
	case "admin_kick_device":
		return "管理员下线设备"
	}
	return t
}

func humanMode(mode string) string {
	switch mode {
	case "view":
		return "观看画面"
	case "control":
		return "远程控制"
	case "files":
		return "文件传输"
	case "terminal":
		return "终端"
	case "relay":
		return "中继连接"
	case "direct", "lan", "wan":
		return "直连"
	}
	return mode
}

func humanReason(r string) string {
	switch strings.ToLower(strings.TrimSpace(r)) {
	case "":
		return ""
	case "local_close", "local", "user_close", "manual":
		return "主动断开"
	case "remote_close", "remote", "peer_close":
		return "对方断开"
	case "signal_lost", "signal_closed":
		return "信令连接断开"
	case "timeout", "deadline":
		return "连接超时"
	case "cancelled", "canceled":
		return "已取消"
	case "worker_exit":
		return "被控进程退出"
	case "error":
		return "连接异常"
	case "admin_end_session", "admin":
		return "管理员结束"
	}
	return r
}

func humanAuditDetail(e AuditEvent) string {
	detail := e.Detail
	if e.Type == "session_start" || e.Type == "session_end" {
		parts := strings.Split(detail, "·")
		var out []string
		for _, p := range parts {
			p = strings.TrimSpace(p)
			switch p {
			case "account":
				out = append(out, "账号设备")
			case "assist":
				out = append(out, "协助码")
			case "code":
				out = append(out, "配对码")
			default:
				if p != "" {
					out = append(out, humanMode(p))
				}
			}
		}
		detail = strings.Join(out, " · ")
	}
	if r := humanReason(e.Reason); r != "" {
		if detail != "" {
			detail += "，原因：" + r
		} else {
			detail = "原因：" + r
		}
	}
	return detail
}

func formatDurationSec(sec int64) string {
	if sec < 0 {
		sec = 0
	}
	d := sec / 86400
	h := (sec % 86400) / 3600
	m := (sec % 3600) / 60
	s := sec % 60
	if d > 0 {
		return fmt.Sprintf("%d天%d小时%d分", d, h, m)
	}
	if h > 0 {
		return fmt.Sprintf("%d小时%d分%d秒", h, m, s)
	}
	if m > 0 {
		return fmt.Sprintf("%d分%d秒", m, s)
	}
	return fmt.Sprintf("%d秒", s)
}

func (m *serverLogManager) cachedRecords(key string) []byte {
	m.mu.Lock()
	defer m.mu.Unlock()
	e, ok := m.recordCache[key]
	if !ok || time.Since(e.at) > 2*time.Second {
		return nil
	}
	return e.result
}

func (m *serverLogManager) storeRecords(key string, b []byte) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if len(m.recordCache) > 32 {
		for k := range m.recordCache {
			delete(m.recordCache, k)
		}
	}
	m.recordCache[key] = recordCacheEntry{at: time.Now(), result: b}
}

// resolveNASPath maps a user-facing NAS path to a writable container path.
func resolveNASPath(raw string) (container, display string, err error) {
	raw = strings.TrimSpace(raw)
	if raw == "" || !strings.HasPrefix(raw, "/") || strings.ContainsAny(raw, "\x00\\") || len(raw) > 240 {
		return "", "", errors.New("请填写以 / 开头的 NAS 绝对路径，例如 /vol1/1000/openremote-logs")
	}
	clean := path.Clean(raw)
	forbidden := []string{"/etc", "/usr", "/bin", "/sbin", "/lib", "/lib64", "/lib32", "/libx32", "/proc", "/sys", "/dev", "/boot", "/run", "/host", "/app"}
	if clean == "/" || clean == "/var" {
		return "", "", errors.New("不能选择系统根目录或系统目录，请选择存储空间下的文件夹（如 /vol1/...）")
	}
	for _, f := range forbidden {
		if clean == f || strings.HasPrefix(clean, f+"/") {
			return "", "", errors.New("不能选择系统目录 " + clean + "，请选择存储空间下的文件夹（如 /vol1/...）")
		}
	}
	container = clean
	if clean != "/data" && !strings.HasPrefix(clean, "/data/") {
		if st, err := os.Stat("/host"); err == nil && st.IsDir() {
			container = path.Join("/host", clean)
		}
	}
	return container, clean, nil
}

func containerToNASDir(containerDir string) string {
	if strings.HasPrefix(containerDir, "/host/") {
		return strings.TrimPrefix(containerDir, "/host")
	}
	return containerDir
}

type gatewayUnixContextKey struct{}

// GatewayConnContext records whether a connection arrived on the Unix socket
// used by the fnOS unified gateway. X-Trim-* identity headers are only trusted
// on such connections so callers on TCP cannot spoof an administrator.
func GatewayConnContext(ctx context.Context, c net.Conn) context.Context {
	viaUnix := false
	if c != nil {
		_, viaUnix = c.LocalAddr().(*net.UnixAddr)
	}
	return context.WithValue(ctx, gatewayUnixContextKey{}, viaUnix)
}

func isFnOSGatewayAdmin(r *http.Request) bool {
	viaUnix, _ := r.Context().Value(gatewayUnixContextKey{}).(bool)
	if !viaUnix {
		return false
	}
	if !strings.EqualFold(strings.TrimSpace(r.Header.Get("X-Trim-Isadmin")), "true") {
		return false
	}
	return strings.TrimSpace(r.Header.Get("X-Trim-Userid")) != ""
}

// requireFnOSAdmin hides the status page and all its APIs from non-admin fnOS
// accounts with a plain 404. Signaling, account APIs and media tunnels are not
// wrapped by this middleware and keep working for every gateway user.
func (b *broker) requireFnOSAdmin(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if !isFnOSGatewayAdmin(r) {
			http.NotFound(w, r)
			return
		}
		next(w, r)
	}
}

func (b *broker) registerServerStatus(mux *http.ServeMux) {
	page := b.requireFnOSAdmin(func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("Content-Security-Policy", "default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'self'; base-uri 'self'; frame-ancestors 'self'")
		_, _ = io.WriteString(w, serverStatusHTML)
	})
	mux.HandleFunc("GET /server-status", page)
	mux.HandleFunc("GET /server-status/{$}", page)
	if b.config.FlutterWebDirectory == "" {
		mux.HandleFunc("GET /{$}", page)
	}
	mux.HandleFunc("GET /server-status/api/overview", b.requireFnOSAdmin(b.statusOverview))
	mux.HandleFunc("GET /server-status/api/records", b.requireFnOSAdmin(b.statusRecords))
	mux.HandleFunc("GET /server-status/api/browse", b.requireFnOSAdmin(b.statusBrowse))
	mux.HandleFunc("POST /server-status/api/mkdir", b.requireFnOSAdmin(b.statusMkdir))
	mux.HandleFunc("POST /server-status/api/log-dir", b.requireFnOSAdmin(b.statusSetLogDir))
	mux.HandleFunc("GET /server-status/api/log-tail", b.requireFnOSAdmin(b.statusLogTail))
	mux.HandleFunc("GET /server-status/api/log-download", b.requireFnOSAdmin(b.statusLogDownload))
}

type activeSessionJSON struct {
	ID          string `json:"id"`
	Kind        string `json:"kind"`
	Mode        string `json:"mode"`
	ModeLabel   string `json:"modeLabel"`
	HostUser    string `json:"hostUser"`
	HostName    string `json:"hostName"`
	HostDevice  string `json:"hostDevice"`
	ViewerUser  string `json:"viewerUser"`
	ViewerName  string `json:"viewerName"`
	ViewerIP    string `json:"viewerIp"`
	HostIP      string `json:"hostIp"`
	Path        string `json:"path"`
	RTT         int64  `json:"rttMs"`
	UpBps       int64  `json:"upBps"`
	DownBps     int64  `json:"downBps"`
	Started     int64  `json:"started"`
	DurationSec int64  `json:"durationSec"`
}

func (b *broker) statusOverview(w http.ResponseWriter, r *http.Request) {
	now := time.Now()
	b.mu.Lock()
	online := 0
	if b.config.Accounts != nil {
		online = len(b.onlineDevicesLocked())
	}
	paths := b.overviewPaths(now)
	active := make([]activeSessionJSON, 0, len(b.sessions))
	for _, s := range b.sessions {
		item := activeSessionJSON{
			ID: s.ID, Kind: s.Kind, Mode: s.Mode, ModeLabel: humanMode(s.Mode),
			HostUser: s.HostUser, HostName: s.HostName, HostDevice: s.HostDevice,
			ViewerUser: s.ViewerUser, ViewerName: s.ViewerName, ViewerIP: s.ViewerIP, HostIP: s.HostIP,
			Started: s.Started, DurationSec: int64(now.Sub(time.Unix(s.Started, 0)).Seconds()),
		}
		if item.ViewerName == "" {
			item.ViewerName = item.ViewerUser
		}
		if item.HostName == "" {
			item.HostName = item.HostDevice
		}
		if s.metrics != nil {
			v := s.metrics.view(now)
			item.Path = v.Path
			item.RTT = v.RTT
			item.UpBps = v.Up
			item.DownBps = v.Down
		}
		active = append(active, item)
	}
	connections := len(b.connections)
	limit := cap(b.connections)
	started := b.started.Unix()
	b.mu.Unlock()

	sort.Slice(active, func(i, j int) bool { return active[i].Started > active[j].Started })

	sockPath := b.config.GatewaySocketPath
	sockReady := false
	if sockPath != "" {
		if st, err := os.Stat(sockPath); err == nil && st.Mode()&os.ModeSocket != 0 {
			sockReady = true
		}
	}
	version := b.config.StatusVersion
	if version == "" {
		version = b.config.Compatibility.ServerVersion
	}
	var sizes statusFileSizes
	logDir, nasDir := "", ""
	if serverLogMgr != nil {
		logDir = serverLogMgr.currentDir()
		nasDir = serverLogMgr.currentNAS()
		if logDir != "" {
			if st, err := os.Stat(filepath.Join(logDir, "server.log")); err == nil {
				sizes.ServerLog = st.Size()
			}
			if st, err := os.Stat(filepath.Join(logDir, "connections.log")); err == nil {
				sizes.ConnectionsLog = st.Size()
			}
		}
	}
	writeJSON(w, 200, map[string]any{
		"ok": true, "now": now.Unix(), "started": started,
		"uptimeSec":     int64(now.Sub(time.Unix(started, 0)).Seconds()),
		"version":       version,
		"onlineDevices": online, "activeSessions": len(active), "paths": paths,
		"connections": connections, "connectionLimit": limit,
		"socketPath": sockPath, "socketReady": sockReady,
		"maxSessionSec": int64(b.config.MaxSession.Seconds()),
		"sessions":      active,
		"fnosUser":      r.Header.Get("X-Trim-Username"),
		"log": map[string]any{
			"dir": logDir, "nasDir": nasDir, "sizes": sizes,
			"dropped": func() uint64 {
				if serverLogMgr != nil {
					return serverLogMgr.dropped.Load()
				}
				return 0
			}(),
			"writable": logDir != "",
		},
	})
}

type statusRecordJSON struct {
	Time         int64  `json:"time"`
	TimeText     string `json:"timeText"`
	Type         string `json:"type"`
	TypeLabel    string `json:"typeLabel"`
	Category     string `json:"category"`
	User         string `json:"user"`
	Actor        string `json:"actor"`
	Device       string `json:"device"`
	DeviceID     string `json:"deviceId"`
	ViewerIP     string `json:"viewerIp"`
	HostIP       string `json:"hostIp"`
	IP           string `json:"ip"`
	DurationSec  int64  `json:"durationSec"`
	DurationText string `json:"durationText"`
	Detail       string `json:"detail"`
}

func readStatusAudit(s *AccountStore, types map[string]bool, offset, limit int) ([]AuditEvent, int, error) {
	s.auditReadMu.Lock()
	defer s.auditReadMu.Unlock()
	f, size, err := s.auditSnapshot()
	if err != nil || f == nil {
		return []AuditEvent{}, 0, err
	}
	defer f.Close()
	keep := offset + limit
	if keep < 64 {
		keep = 64
	}
	if keep > 20000 {
		keep = 20000
	}
	ring := make([]AuditEvent, keep)
	total := 0
	cutoff := s.cutoff(time.Now())
	err = scanAudit(io.LimitReader(f, size), func(e AuditEvent) {
		if e.Time < cutoff || (types != nil && !types[e.Type]) {
			return
		}
		ring[total%keep] = e
		total++
	})
	if err != nil {
		return nil, 0, err
	}
	out := make([]AuditEvent, 0, limit)
	for k := offset; k < offset+limit && k < total; k++ {
		pos := total - 1 - k
		if pos < 0 || pos < total-keep {
			continue
		}
		out = append(out, ring[pos%keep])
	}
	return out, total, nil
}

func (b *broker) statusRecords(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	filter := q.Get("filter")
	if filter == "" {
		filter = "session"
	}
	var types map[string]bool
	switch filter {
	case "session":
		types = map[string]bool{"session_start": true, "session_end": true}
	case "login":
		types = map[string]bool{"login": true, "login_failed": true}
	case "all":
		types = nil
	default:
		if !slices.Contains(auditTypes, filter) {
			accountError(w, 400, "未知记录类型")
			return
		}
		types = map[string]bool{filter: true}
	}
	offset := 0
	if v, err := strconv.Atoi(q.Get("offset")); err == nil && v > 0 {
		offset = min(v, 50000)
	}
	limit := 30
	if v, err := strconv.Atoi(q.Get("limit")); err == nil && v > 0 {
		limit = min(v, 100)
	}
	s := b.config.Accounts
	if s == nil {
		writeJSON(w, 200, map[string]any{"events": []statusRecordJSON{}, "total": 0, "offset": offset, "limit": limit})
		return
	}
	cacheKey := fmt.Sprintf("%s|%d|%d", filter, offset, limit)
	if serverLogMgr != nil {
		if cached := serverLogMgr.cachedRecords(cacheKey); cached != nil {
			w.Header().Set("Content-Type", "application/json; charset=utf-8")
			_, _ = w.Write(cached)
			return
		}
	}
	raw, total, err := readStatusAudit(s, types, offset, limit)
	if err != nil {
		accountError(w, 503, "读取连接记录失败")
		return
	}
	// Resolve device names once per account for the current page only.
	deviceNames := map[string]map[string]string{}
	for _, e := range raw {
		if e.User == "" || e.Device == "" {
			continue
		}
		if _, done := deviceNames[e.User]; done {
			continue
		}
		m := map[string]string{}
		if list, err := s.knownDevices(e.User); err == nil {
			for _, d := range list {
				m[d.ID] = d.Name
			}
		}
		deviceNames[e.User] = m
	}
	items := make([]statusRecordJSON, 0, len(raw))
	for _, e := range raw {
		category := "other"
		switch {
		case e.Type == "session_start" || e.Type == "session_end":
			category = "session"
		case strings.HasPrefix(e.Type, "login") || strings.Contains(e.Type, "2fa"):
			category = "login"
		case e.Type == "register" || e.Type == "password_reset" || strings.HasPrefix(e.Type, "device_"):
			category = "account"
		}
		deviceLabel := e.Device
		if name := deviceNames[e.User][e.Device]; name != "" {
			deviceLabel = name
		}
		durText := "—"
		if e.Type == "session_end" && e.Duration > 0 {
			durText = formatDurationSec(e.Duration)
		} else if e.Type == "session_start" {
			durText = "开始于此时"
		}
		items = append(items, statusRecordJSON{
			Time: e.Time, TimeText: time.Unix(e.Time, 0).In(statusZone).Format("2006-01-02 15:04:05"),
			Type: e.Type, TypeLabel: auditTypeLabel(e.Type), Category: category,
			User: e.User, Actor: e.Actor, Device: deviceLabel, DeviceID: e.Device,
			ViewerIP: canonicalIP(e.ViewerIP), HostIP: canonicalIP(e.HostIP), IP: canonicalIP(e.IP),
			DurationSec: e.Duration, DurationText: durText, Detail: humanAuditDetail(e),
		})
	}
	payload := map[string]any{"events": items, "total": total, "offset": offset, "limit": limit}
	if serverLogMgr != nil {
		if bts, err := json.Marshal(payload); err == nil {
			serverLogMgr.storeRecords(cacheKey, bts)
		}
	}
	writeJSON(w, 200, payload)
}

type browseDirEntry struct {
	Name  string `json:"name"`
	Path  string `json:"path"`
	Label string `json:"label,omitempty"`
}

func (b *broker) statusBrowse(w http.ResponseWriter, r *http.Request) {
	rawDir := strings.TrimSpace(r.URL.Query().Get("path"))
	if rawDir == "" {
		rawDir = strings.TrimSpace(r.URL.Query().Get("dir"))
	}
	var containerDir, display string
	var out []browseDirEntry
	if rawDir == "" || rawDir == "/" {
		display = ""
		if st, err := os.Stat("/data"); err == nil && st.IsDir() {
			out = append(out, browseDirEntry{Name: "data", Path: "/data", Label: "应用默认数据目录（推荐，自带持久化）"})
		}
		skipRoot := map[string]bool{"proc": true, "sys": true, "dev": true, "etc": true, "usr": true, "bin": true, "sbin": true, "lib": true, "lib64": true, "lib32": true, "libx32": true, "boot": true, "run": true, "var": true, "root": true, "app": true, "tmp": true, "host": true, "data": true}
		scanBase := "/"
		if st, err := os.Stat("/host"); err == nil && st.IsDir() {
			scanBase = "/host"
		}
		if entries, err := os.ReadDir(scanBase); err == nil {
			for _, en := range entries {
				name := en.Name()
				if strings.HasPrefix(name, ".") || skipRoot[name] {
					continue
				}
				if st, err := os.Stat(filepath.Join(scanBase, name)); err == nil && st.IsDir() {
					p := "/" + name
					label := p
					if strings.HasPrefix(name, "vol") && len(name) > 3 {
						label = "NAS 存储空间 " + p
					}
					out = append(out, browseDirEntry{Name: name, Path: p, Label: label})
				}
			}
		}
	} else {
		var err error
		containerDir, display, err = resolveNASPath(rawDir)
		if err != nil {
			accountError(w, 400, err.Error())
			return
		}
		entries, err := os.ReadDir(containerDir)
		if err != nil {
			accountError(w, 400, "无法读取该目录（不存在或无权限）："+err.Error())
			return
		}
		for _, en := range entries {
			name := en.Name()
			if strings.HasPrefix(name, ".") {
				continue
			}
			full := filepath.Join(containerDir, name)
			if st, err := os.Stat(full); err == nil && st.IsDir() {
				p := path.Join(display, name)
				out = append(out, browseDirEntry{Name: name, Path: p})
			}
		}
	}
	if out == nil {
		out = []browseDirEntry{}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Path < out[j].Path })
	parent := ""
	if display != "" {
		p := path.Dir(display)
		if p != "/" {
			parent = p
		}
	}
	roots := []browseDirEntry{}
	if st, err := os.Stat("/data"); err == nil && st.IsDir() {
		roots = append(roots, browseDirEntry{Name: "data", Path: "/data", Label: "默认数据目录（推荐）"})
	}
	scanRoot := "/host"
	if st, err := os.Stat(scanRoot); err != nil || !st.IsDir() {
		scanRoot = "/"
	}
	skipRootNames := map[string]bool{"proc": true, "sys": true, "dev": true, "etc": true, "usr": true, "bin": true, "sbin": true, "lib": true, "lib64": true, "lib32": true, "libx32": true, "boot": true, "run": true, "var": true, "root": true, "app": true, "tmp": true, "host": true, "data": true, "opt": true, "srv": true, "media": true, "mnt": true, "home": true, "workspace": true}
	if entries, err := os.ReadDir(scanRoot); err == nil {
		for _, en := range entries {
			name := en.Name()
			if strings.HasPrefix(name, ".") || skipRootNames[name] {
				continue
			}
			if st, err := os.Stat(filepath.Join(scanRoot, name)); err == nil && st.IsDir() {
				p := "/" + name
				label := "存储目录 " + p
				if strings.HasPrefix(name, "vol") {
					label = "NAS 存储空间 " + p
				}
				roots = append(roots, browseDirEntry{Name: name, Path: p, Label: label})
			}
		}
	}
	writeJSON(w, 200, map[string]any{"path": display, "parent": parent, "dirs": out, "roots": roots})
}

func (b *broker) statusMkdir(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Parent string `json:"parent"`
		Name   string `json:"name"`
	}
	if err := json.NewDecoder(io.LimitReader(r.Body, 4096)).Decode(&req); err != nil {
		accountError(w, 400, "请求格式错误")
		return
	}
	containerParent, displayParent, err := resolveNASPath(req.Parent)
	if err != nil {
		accountError(w, 400, err.Error())
		return
	}
	p, err := createSubdirChecked(containerParent, displayParent, req.Name)
	if err != nil {
		accountError(w, 400, err.Error())
		return
	}
	writeJSON(w, 200, map[string]any{"ok": true, "path": p})
}

func createSubdirChecked(containerParent, displayParent, rawName string) (string, error) {
	name := strings.TrimSpace(rawName)
	if name == "" || len(name) > 100 || strings.ContainsAny(name, "/\\") || strings.HasPrefix(name, ".") || strings.IndexFunc(name, unicode.IsControl) >= 0 {
		return "", errors.New("文件夹名称不合法（不能含斜杠、不能以点开头，长度 1-100）")
	}
	targetContainer := filepath.Join(containerParent, name)
	if err := os.MkdirAll(targetContainer, 0o755); err != nil {
		return "", errors.New("创建文件夹失败：" + err.Error())
	}
	probe := filepath.Join(targetContainer, ".or-write-test")
	if err := os.WriteFile(probe, []byte("ok"), 0o600); err != nil {
		return "", errors.New("文件夹已创建但不可写：" + err.Error())
	}
	_ = os.Remove(probe)
	return path.Join(displayParent, name), nil
}

func (b *broker) statusSetLogDir(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Path string `json:"path"`
	}
	if err := json.NewDecoder(io.LimitReader(r.Body, 4096)).Decode(&req); err != nil {
		accountError(w, 400, "请求格式错误")
		return
	}
	containerDir, nasPath, err := resolveNASPath(req.Path)
	if err != nil {
		accountError(w, 400, err.Error())
		return
	}
	if serverLogMgr == nil {
		accountError(w, 503, "日志服务未启用")
		return
	}
	if err := serverLogMgr.switchDir(containerDir, nasPath); err != nil {
		accountError(w, 400, "设置失败："+err.Error())
		return
	}
	writeJSON(w, 200, map[string]any{"ok": true, "dir": containerDir, "nasDir": nasPath})
}

func statusLogFilePath(r *http.Request) (string, string, error) {
	if serverLogMgr == nil || serverLogMgr.currentDir() == "" {
		return "", "", errors.New("日志目录尚未就绪")
	}
	name := r.URL.Query().Get("name")
	switch name {
	case "connections":
		return filepath.Join(serverLogMgr.currentDir(), "connections.log"), "connections.log", nil
	default:
		return filepath.Join(serverLogMgr.currentDir(), "server.log"), "server.log", nil
	}
}

func (b *broker) statusLogTail(w http.ResponseWriter, r *http.Request) {
	p, name, err := statusLogFilePath(r)
	if err != nil {
		accountError(w, 503, err.Error())
		return
	}
	f, err := os.Open(p)
	if err != nil {
		writeJSON(w, 200, map[string]any{"name": name, "text": "（暂无日志内容）"})
		return
	}
	defer f.Close()
	st, _ := f.Stat()
	var start int64
	if st != nil && st.Size() > 64<<10 {
		start = st.Size() - 64<<10
	}
	_, _ = f.Seek(start, io.SeekStart)
	data, _ := io.ReadAll(io.LimitReader(f, 64<<10))
	text := strings.TrimRight(string(data), "\n")
	if idx := strings.IndexByte(text, '\n'); start > 0 && idx >= 0 {
		text = text[idx+1:]
	}
	lines := strings.Split(text, "\n")
	if len(lines) > 150 {
		lines = lines[len(lines)-150:]
		text = strings.Join(lines, "\n")
	}
	writeJSON(w, 200, map[string]any{"name": name, "text": text})
}

func (b *broker) statusLogDownload(w http.ResponseWriter, r *http.Request) {
	p, name, err := statusLogFilePath(r)
	if err != nil {
		accountError(w, 503, err.Error())
		return
	}
	f, err := os.Open(p)
	if err != nil {
		accountError(w, 404, "日志文件暂不存在")
		return
	}
	defer f.Close()
	filename := "openremote-" + strings.TrimSuffix(name, ".log") + "-" + time.Now().In(statusZone).Format("20060102-150405") + ".log"
	w.Header().Set("Content-Type", "text/plain; charset=utf-8")
	w.Header().Set("Content-Disposition", `attachment; filename="`+filename+`"`)
	w.Header().Set("Cache-Control", "no-store")
	_, _ = io.Copy(w, f)
}
