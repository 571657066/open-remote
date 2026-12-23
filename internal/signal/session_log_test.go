// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package signal

import (
	"bytes"
	"encoding/json"
	"log/slog"
	"testing"
)

func TestSessionEndReasons(t *testing.T) {
	var buf bytes.Buffer
	b := broker{sessions: map[string]*activeSession{}}
	b.diagnostics = slog.New(slog.NewJSONHandler(&buf, nil))
	b.config.Accounts = &AccountStore{directory: t.TempDir()}
	for _, reason := range []string{"max_session_timeout", "host_disconnected", "viewer_disconnected", "handoff_grace_expired", "host_ice_restart_failed", "viewer_ice_restart_failed", "auth_invalidated", "host_ping_timeout", "viewer_ping_timeout", "admin_cancelled", "normal_close"} {
		buf.Reset()
		b.trackSession(joinRequest{hostUser: "private@example.org"}, ModeControl, func() {})(reason, 2)
		var row map[string]any
		if json.Unmarshal(buf.Bytes(), &row) != nil || row["reason"] != reason || row["restarts"] != float64(2) || bytes.Contains(buf.Bytes(), []byte("private")) {
			t.Fatal(buf.String())
		}
		events, _, err := b.config.Accounts.readAudit(AuditQuery{Type: "session_end", Limit: 1})
		if err != nil || len(events) != 1 || events[0].Reason != reason {
			t.Fatal(events, err)
		}
	}
}
