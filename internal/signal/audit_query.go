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
	"cmp"
	"container/heap"
	"io"
	"net/netip"
	"slices"
	"strings"
	"time"
)

func (q AuditQuery) validSort() bool {
	switch q.Sort {
	case "":
		return q.Order == ""
	case "time", "type", "user", "actor", "device", "detail", "duration", "ip", "viewerIp", "hostIp":
		return q.Order == "asc" || q.Order == "desc"
	}
	return false
}

type auditRow struct {
	event  AuditEvent
	seq    int
	text   string
	number int64
	addr   netip.Addr
	empty  bool
}

func (e AuditEvent) row(key string, seq int) auditRow {
	r := auditRow{event: e, seq: seq}
	switch key {
	case "":
		return r
	case "time":
		r.number = e.Time
		return r
	case "duration":
		r.number = e.Duration
		r.empty = e.Type != "session_end" && e.Duration == 0
		return r
	case "type":
		r.text = e.Type
	case "user":
		r.text = e.User
	case "actor":
		r.text = e.Actor
	case "device":
		r.text = e.Device
	case "detail":
		r.text = e.Detail
	case "ip":
		r.text = e.IP
	case "viewerIp":
		r.text = e.ViewerIP
	case "hostIp":
		r.text = e.HostIP
	}
	if key == "ip" || key == "viewerIp" || key == "hostIp" {
		r.addr, _ = netip.ParseAddr(r.text)
		r.empty = !r.addr.IsValid()
		r.text = ""
	} else {
		r.empty = r.text == "" || r.text == "—" || r.text == "未知"
	}
	return r
}

// Retain only the best offset+limit matches. The heap root is the worst
// retained row. Equal keys always fall back to newest append first.
type auditPage struct {
	rows []auditRow
	desc bool
}

func (p *auditPage) compare(a, b auditRow) int {
	if a.empty != b.empty {
		if a.empty {
			return 1
		}
		return -1
	}
	n := cmp.Compare(a.number, b.number)
	if a.addr.IsValid() && b.addr.IsValid() {
		if a.addr.Is4() != b.addr.Is4() {
			if a.addr.Is4() {
				return -1
			}
			return 1
		}
		n = a.addr.Compare(b.addr)
	} else if n == 0 && !a.empty {
		n = strings.Compare(a.text, b.text)
	}
	if n == 0 {
		return cmp.Compare(b.seq, a.seq)
	}
	if p.desc {
		return -n
	}
	return n
}
func (p *auditPage) Len() int           { return len(p.rows) }
func (p *auditPage) Less(i, j int) bool { return p.compare(p.rows[i], p.rows[j]) > 0 }
func (p *auditPage) Swap(i, j int)      { p.rows[i], p.rows[j] = p.rows[j], p.rows[i] }
func (p *auditPage) Push(x any)         { p.rows = append(p.rows, x.(auditRow)) }
func (p *auditPage) Pop() any           { i := len(p.rows) - 1; r := p.rows[i]; p.rows = p.rows[:i]; return r }

func (s *AccountStore) readAudit(q AuditQuery) ([]AuditEvent, int, error) {
	s.auditReadMu.Lock()
	defer s.auditReadMu.Unlock()
	page := []AuditEvent{}
	f, size, err := s.auditSnapshot()
	if err != nil || f == nil {
		return page, 0, err
	}
	defer f.Close()
	cutoff := s.cutoff(time.Now())
	p := auditPage{desc: q.Order == "desc"}
	total := 0
	err = scanAudit(io.LimitReader(f, size), func(e AuditEvent) {
		if e.Time < cutoff || q.User != "" && q.User != e.User && q.User != e.Actor || q.Type != "" && q.Type != e.Type {
			return
		}
		e.IP, e.ViewerIP, e.HostIP = canonicalIP(e.IP), canonicalIP(e.ViewerIP), canonicalIP(e.HostIP)
		if q.IP != "" && q.IP != e.IP && q.IP != e.ViewerIP && q.IP != e.HostIP {
			return
		}
		total++
		r := e.row(q.Sort, total)
		if p.Len()-q.Offset < q.Limit {
			heap.Push(&p, r)
		} else if p.Len() > 0 && p.compare(r, p.rows[0]) < 0 {
			p.rows[0] = r
			heap.Fix(&p, 0)
		}
	})
	if err != nil {
		return nil, 0, err
	}
	if total > q.Offset {
		slices.SortFunc(p.rows, p.compare)
		for _, r := range p.rows[q.Offset:] {
			page = append(page, r.event)
		}
	}
	return page, total, nil
}
