// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only.

package signal

import (
	"errors"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"
)

var fnosUIDRule = regexp.MustCompile(`^[0-9]{1,20}$`)

// fnosAccountLogin exchanges a verified fnOS unified gateway identity for a
// normal OpenRemote account session. It is only reachable on the Unix socket
// connected to the fnOS gateway, never on TCP listeners.
func (b *broker) fnosAccountLogin(w http.ResponseWriter, r *http.Request) {
	if b.config.Accounts == nil {
		http.NotFound(w, r)
		return
	}
	viaUnix, _ := r.Context().Value(gatewayUnixContextKey{}).(bool)
	if !viaUnix {
		http.NotFound(w, r)
		return
	}
	uids := r.Header.Values("X-Trim-Userid")
	if len(uids) != 1 || !fnosUIDRule.MatchString(uids[0]) {
		http.NotFound(w, r)
		return
	}
	uid := uids[0]
	if !b.admit("credentials", b.requestIP(r)) {
		accountError(w, http.StatusTooManyRequests, "尝试次数过多，请稍后再试")
		return
	}
	var input Credentials
	if !decodeAccountJSON(w, r, &input) {
		return
	}
	if !validLoginDevice(input.Device) {
		accountError(w, http.StatusBadRequest, "设备信息无效")
		return
	}
	fnosName := cleanFnOSDisplayName(r.Header.Get("X-Trim-Username"), uid)
	session, err := b.config.Accounts.loginOrCreateFnOS(uid, fnosName, input.Device, b.clientIP(r))
	if err != nil {
		if errors.Is(err, errAccountsFull) || errors.Is(err, errDevicesFull) {
			accountError(w, http.StatusConflict, err.Error())
		} else {
			accountError(w, http.StatusServiceUnavailable, "无法完成飞牛账号登录，请稍后重试")
		}
		return
	}
	if input.Device != nil {
		b.devicesChanged(session.User)
	}
	writeJSON(w, http.StatusOK, session)
}

func cleanFnOSDisplayName(raw, uid string) string {
	name := strings.TrimSpace(raw)
	if name == "" || utf8.RuneCountInString(name) > 64 {
		return "uid-" + uid
	}
	for _, r := range name {
		if unicode.IsControl(r) {
			return "uid-" + uid
		}
	}
	return name
}

// loginOrCreateFnOS maps a trusted fnOS UID to a dedicated OpenRemote account
// (creating it on first use) and issues a standard session with device binding.
func (s *AccountStore) loginOrCreateFnOS(uid, fnosUser string, device *LoginDevice, ip string) (AccountSession, error) {
	if !fnosUIDRule.MatchString(uid) {
		return AccountSession{}, errBadCredentials
	}
	user := "fnos-" + uid + "@fnos.local"
	file := s.userFile(user)

	s.mu.Lock()
	var record credentialRecord
	var version string
	readErr := readJSON(file, &record)
	created := false
	if readErr != nil {
		if !errors.Is(readErr, os.ErrNotExist) {
			s.mu.Unlock()
			return AccountSession{}, readErr
		}
		entries, err := os.ReadDir(filepath.Dir(file))
		if err != nil {
			s.mu.Unlock()
			return AccountSession{}, err
		}
		if countRecords(entries) >= s.maxAccounts {
			s.mu.Unlock()
			return AccountSession{}, errAccountsFull
		}
		pwd, err := randomHex(24)
		if err != nil {
			s.mu.Unlock()
			return AccountSession{}, err
		}
		fresh, err := newCredential(user, pwd)
		if err != nil {
			s.mu.Unlock()
			return AccountSession{}, err
		}
		now := time.Now().Unix()
		fresh.GatewayOnly = true
		fresh.CreatedAt, fresh.LastLogin = now, now
		fresh.RegistrationIP, fresh.LastLoginIP = ip, ip
		if err = atomicJSON(file, fresh); err != nil {
			s.mu.Unlock()
			return AccountSession{}, err
		}
		version = fresh.SessionVersion
		created = true
	} else {
		version = record.SessionVersion
		if !record.GatewayOnly {
			// Defend against a pre-registered squatter on the deterministic
			// internal key: rotate salt/hash and revoke all prior sessions.
			pwd, err := randomHex(24)
			if err != nil {
				s.mu.Unlock()
				return AccountSession{}, err
			}
			fresh, err := newCredential(user, pwd)
			if err != nil {
				s.mu.Unlock()
				return AccountSession{}, err
			}
			newVer, err := randomHex(16)
			if err != nil {
				s.mu.Unlock()
				return AccountSession{}, err
			}
			record.Salt, record.Hash = fresh.Salt, fresh.Hash
			record.TOTPSecret, record.RecoveryHashes = "", nil
			record.GatewayOnly = true
			record.SessionVersion = newVer
			version = newVer
		}
		record.LastLogin = time.Now().Unix()
		record.LastLoginIP = ip
		if err := atomicJSON(file, record); err != nil {
			s.mu.Unlock()
			return AccountSession{}, err
		}
	}
	s.mu.Unlock()
	if created {
		s.audit(AuditEvent{Type: "register", User: user, IP: ip, Detail: "飞牛账号 " + fnosUser + " (UID " + uid + ")"})
	}

	session, err := s.createSessionFrom(user, device, version, ip, false)
	if err != nil {
		return AccountSession{}, err
	}
	s.audit(AuditEvent{Type: "login", User: user, IP: ip, Device: deviceIDOf(device), Detail: "飞牛账号 " + fnosUser})
	return session, nil
}
