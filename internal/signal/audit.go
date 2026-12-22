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
	"encoding/json"

	"log"

	"os"
	"path/filepath"

	"time"
)

// AuditEvent is one line of account-dir/events.jsonl.
type AuditEvent struct {
	sessionSources
	Time int64  `json:"time"`
	Type string `json:"type"`
	// User is the account the event is about; Actor is the administrator
	// when an administrator did it.
	User     string `json:"user,omitempty"`
	Actor    string `json:"actor,omitempty"`
	IP       string `json:"ip,omitempty"`
	Device   string `json:"device,omitempty"`
	Detail   string `json:"detail,omitempty"`
	Reason   string `json:"reason,omitempty"`
	Duration int64  `json:"duration,omitempty"` // seconds, for session_end
}

// Audit event types.
var auditTypes = []string{
	"register", "password_reset", "login", "login_failed", "account_locked",
	"2fa_enabled", "2fa_disabled", "2fa_recovery_regenerated", "2fa_reset",
	"session_start", "session_end", "device_bind", "device_remove",
	"admin_disable", "admin_enable", "admin_unlock", "admin_logout", "admin_reset_2fa",
	"admin_kick_device", "admin_remove_device", "admin_end_session",
	"admin_push_notification", "admin_delete_notification", "admin_wallpaper_upload",
}

func (s *AccountStore) auditPath() string { return filepath.Join(s.directory, "events.jsonl") }

// audit appends one event. Failures are logged and never block the action.
func (s *AccountStore) audit(event AuditEvent) {
	if s == nil {
		return
	}
	if event.Time == 0 {
		event.Time = time.Now().Unix()
	}
	line, err := json.Marshal(event)
	if err != nil {
		return
	}
	s.auditMu.Lock()
	defer s.auditMu.Unlock()
	file, err := os.OpenFile(s.auditPath(), os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0600)
	if err != nil {
		log.Printf("audit log: %v", err)
		return
	}
	defer file.Close()
	if _, err := file.Write(append(line, '\n')); err != nil {
		log.Printf("audit log: %v", err)
	}
}

// AuditQuery filters the log; newest events come first.
type AuditQuery struct {
	IP, Sort, Order string
	User            string
	Type            string
	Offset          int
	Limit           int
}
