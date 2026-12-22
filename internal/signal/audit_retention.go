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
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"log"
	"os"
	"path/filepath"
	"time"
)

const DefaultAuditDays = 90

func (s *AccountStore) retentionDays() int {
	if s.auditDays == 0 {
		return DefaultAuditDays
	}
	return s.auditDays
}
func (s *AccountStore) cutoff(now time.Time) int64 {
	return now.Unix() - int64(s.retentionDays())*86400
}

// StartAuditRetention is called once, before the HTTP server starts.
func (s *AccountStore) StartAuditRetention(ctx context.Context, days int) error {
	if days < 1 || days > 36500 {
		return errors.New("audit-retention-days must be 1 to 36500")
	}
	s.auditDays = days
	if err := s.compactAudit(time.Now()); err != nil {
		return err
	}
	go func() {
		t := time.NewTicker(time.Hour)
		defer t.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case now := <-t.C:
				if err := s.compactAudit(now); err != nil {
					log.Print("audit retention failed")
				}
			}
		}
	}()
	return nil
}

// Capture a complete prefix while no append is in progress. Scanning it does
// not take the writer lock. Readers and compaction share auditReadMu.
func (s *AccountStore) auditSnapshot() (*os.File, int64, error) {
	s.auditMu.Lock()
	defer s.auditMu.Unlock()
	f, e := os.Open(s.auditPath())
	if os.IsNotExist(e) {
		return nil, 0, nil
	}
	if e != nil {
		return nil, 0, e
	}
	st, e := f.Stat()
	if e != nil {
		f.Close()
		return nil, 0, e
	}
	return f, st.Size(), nil
}

func (s *AccountStore) compactAudit(now time.Time) error {
	s.auditReadMu.Lock()
	defer s.auditReadMu.Unlock()
	f, size, e := s.auditSnapshot()
	if e != nil || f == nil {
		return e
	}
	defer f.Close()
	cutoff := s.cutoff(now)
	// Copy retained lines verbatim, preserving unknown fields on downgrade.
	// Delay creating a replacement until the first expired record.
	r := bufio.NewReader(io.LimitReader(f, size))
	var tmp *os.File
	var out *bufio.Writer
	var pos int64
	for {
		line, err := r.ReadBytes('\n')
		if err != nil && err != io.EOF {
			return err
		}
		var stamp struct {
			Time int64 `json:"time"`
		}
		expired := json.Unmarshal(line, &stamp) == nil && stamp.Time > 0 && stamp.Time < cutoff
		if expired && tmp == nil {
			tmp, e = os.CreateTemp(filepath.Dir(s.auditPath()), pendingPrefix)
			if e != nil {
				return e
			}
			defer os.Remove(tmp.Name())
			defer tmp.Close()
			if _, e = io.CopyN(tmp, io.NewSectionReader(f, 0, pos), pos); e != nil {
				return e
			}
			out = bufio.NewWriter(tmp)
		}
		if out != nil && !expired {
			if _, e = out.Write(line); e != nil {
				return e
			}
		}
		pos += int64(len(line))
		if err == io.EOF {
			break
		}
	}
	if tmp == nil {
		return nil
	}
	if pos != size {
		return io.ErrUnexpectedEOF
	}
	if e = out.Flush(); e != nil {
		return e
	}
	if e = tmp.Sync(); e != nil {
		return e
	}
	// Include every concurrent append before replacing the old file atomically.
	s.auditMu.Lock()
	defer s.auditMu.Unlock()
	if _, e = io.Copy(tmp, f); e != nil {
		return e
	}
	if e = tmp.Sync(); e != nil {
		return e
	}
	if e = tmp.Close(); e != nil {
		return e
	}
	if e = f.Close(); e != nil {
		return e
	}
	return os.Rename(tmp.Name(), s.auditPath())
}

func scanAudit(r io.Reader, visit func(AuditEvent)) error {
	scanner := bufio.NewScanner(r)
	scanner.Buffer(make([]byte, 64<<10), 1<<20)
	for scanner.Scan() {
		var event AuditEvent
		if json.Unmarshal(bytes.TrimSpace(scanner.Bytes()), &event) == nil {
			visit(event)
		}
	}
	return scanner.Err()
}
