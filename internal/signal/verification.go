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
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/binary"
	"errors"
	"fmt"
	"regexp"
	"strings"
	"sync"
	"time"
)

const (
	emailCodeTTL          = 10 * time.Minute
	emailCodeCooldown     = 60 * time.Second
	emailCodeMaxAttempts  = 5
	emailCodeWindow       = 15 * time.Minute
	emailCodeMaxPerWindow = 5
	maxPendingEmailCodes  = 4096
)

var (
	emailCodeRule    = regexp.MustCompile(`^[0-9]{6}$`)
	errEmailCodeRate = errors.New("验证码发送过于频繁，请稍后再试")
	errEmailCodeBusy = errors.New("邮件服务繁忙，请稍后再试")
)

type pendingEmailCode struct {
	hasCode     bool
	salt        [16]byte
	codeHash    [sha256.Size]byte
	expires     time.Time
	sentAt      time.Time
	attempts    int
	windowStart time.Time
	windowCount int
	sending     bool
}

type emailCodeStore struct {
	mu      sync.Mutex
	entries map[string]*pendingEmailCode
}

func newEmailCodeStore() *emailCodeStore {
	return &emailCodeStore{entries: make(map[string]*pendingEmailCode)}
}

func randomSixDigitCode() (string, error) {
	// Rejection sampling over uint32 avoids modulo bias across 000000..999999.
	const limit = (1 << 32 / 1_000_000) * 1_000_000
	var buf [4]byte
	for {
		if _, err := rand.Read(buf[:]); err != nil {
			return "", err
		}
		v := binary.BigEndian.Uint32(buf[:])
		if v < limit {
			return fmt.Sprintf("%06d", v%1_000_000), nil
		}
	}
}

func hashEmailCode(salt [16]byte, code string) [sha256.Size]byte {
	h := sha256.New()
	h.Write(salt[:])
	h.Write([]byte(code))
	var out [sha256.Size]byte
	h.Sum(out[:0])
	return out
}

func (s *emailCodeStore) beginSend(email string, now time.Time) (string, error) {
	code, err := randomSixDigitCode()
	if err != nil {
		return "", err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	for k, e := range s.entries {
		if !e.sending && !now.Before(e.expires) && now.Sub(e.windowStart) >= emailCodeWindow {
			delete(s.entries, k)
		}
	}
	entry := s.entries[email]
	if entry != nil {
		if entry.sending || (!entry.sentAt.IsZero() && now.Sub(entry.sentAt) < emailCodeCooldown) {
			return "", errEmailCodeRate
		}
		if now.Sub(entry.windowStart) >= emailCodeWindow {
			entry.windowStart = now
			entry.windowCount = 0
		}
		if entry.windowCount >= emailCodeMaxPerWindow {
			return "", errEmailCodeRate
		}
		entry.sending = true
		return code, nil
	}
	if len(s.entries) >= maxPendingEmailCodes {
		return "", errEmailCodeBusy
	}
	s.entries[email] = &pendingEmailCode{
		windowStart: now,
		sending:     true,
	}
	return code, nil
}

func (s *emailCodeStore) finishSend(email, code string, now time.Time, ok bool) (time.Time, error) {
	var salt [16]byte
	if ok {
		if _, err := rand.Read(salt[:]); err != nil {
			ok = false
		}
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	entry := s.entries[email]
	if entry == nil {
		return time.Time{}, errors.New("missing email code state")
	}
	entry.sending = false
	if !ok {
		if entry.windowCount == 0 && !entry.hasCode {
			delete(s.entries, email)
		}
		return time.Time{}, nil
	}
	entry.salt = salt
	entry.codeHash = hashEmailCode(salt, code)
	// An empty code reserves the same cooldown for a reset request that did
	// not send mail, without creating any usable challenge.
	entry.hasCode = code != ""
	entry.expires = now.Add(emailCodeTTL)
	entry.sentAt = now
	entry.attempts = 0
	if now.Sub(entry.windowStart) >= emailCodeWindow {
		entry.windowStart = now
		entry.windowCount = 0
	}
	entry.windowCount++
	return entry.expires, nil
}

// verifyAndConsume checks the 6-digit code for email. Matching codes are
// immediately invalidated; wrong guesses count towards emailCodeMaxAttempts.
func (s *emailCodeStore) verifyAndConsume(email, code string, now time.Time) bool {
	trimmed := strings.TrimSpace(code)
	if !emailCodeRule.MatchString(trimmed) {
		return false
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	entry := s.entries[email]
	if entry == nil || !entry.hasCode || !now.Before(entry.expires) || entry.attempts >= emailCodeMaxAttempts {
		return false
	}
	digest := hashEmailCode(entry.salt, trimmed)
	if subtle.ConstantTimeCompare(entry.codeHash[:], digest[:]) != 1 {
		entry.attempts++
		if entry.attempts >= emailCodeMaxAttempts {
			entry.hasCode = false
			entry.codeHash = [sha256.Size]byte{}
			entry.expires = time.Time{}
		}
		return false
	}
	entry.hasCode = false
	entry.codeHash = [sha256.Size]byte{}
	entry.expires = time.Time{}
	return true
}
