// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package hostio

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"net"
	"strings"
)

// LoopbackRouteSDP validates remote ICE destinations for synthetic local-only
// experiments. SDP contains credentials and must not be logged by callers.
func LoopbackRouteSDP(sdp string) bool {
	count := 0
	for _, line := range strings.Split(sdp, "\n") {
		line = strings.TrimSpace(line)
		if !strings.HasPrefix(line, "a=candidate:") {
			continue
		}
		fields := strings.Fields(line)
		if len(fields) < 8 || !strings.EqualFold(fields[2], "udp") {
			return false
		}
		ip := net.ParseIP(fields[4])
		if ip == nil || ip.To4() == nil || !ip.IsLoopback() {
			return false
		}
		count++
	}
	return count > 0
}

const RouteChunkBytes = 4096
const RouteMaxSDP = 48 << 10
const RouteMaxMessage = 8192

// RouteMessage is exchanged only over the established authenticated DTLS
// channel. SDP chunks contain ICE credentials and must never be logged.
type RouteMessage struct {
	Kind             string `json:"kind"`
	Version          int    `json:"version,omitempty"`
	ID               string `json:"id,omitempty"`
	Phase            string `json:"phase,omitempty"`
	Index            int    `json:"index,omitempty"`
	Total            int    `json:"total,omitempty"`
	Digest           string `json:"digest,omitempty"`
	Data             []byte `json:"data,omitempty"`
	Error            string `json:"error,omitempty"`
	ClipboardBarrier bool   `json:"clipboardBarrier,omitempty"`
}

func SplitRouteSDP(id, phase, sdp string) ([]RouteMessage, error) {
	data := []byte(sdp)
	if !ValidDisplayID(id) || (phase != "offer" && phase != "answer") || len(data) == 0 || len(data) > RouteMaxSDP || !strings.HasPrefix(sdp, "v=0") {
		return nil, fmt.Errorf("invalid route SDP")
	}
	hash := sha256.Sum256(data)
	digest := hex.EncodeToString(hash[:])
	total := (len(data) + RouteChunkBytes - 1) / RouteChunkBytes
	out := make([]RouteMessage, 0, total)
	for i := 0; i < total; i++ {
		start := i * RouteChunkBytes
		end := min(start+RouteChunkBytes, len(data))
		out = append(out, RouteMessage{Kind: "sdp", Version: 1, ID: id, Phase: phase, Index: i, Total: total, Digest: digest, Data: append([]byte(nil), data[start:end]...)})
	}
	return out, nil
}

// RouteAssembler is used by one pending transaction on a reliable ordered
// channel. Callers enforce request identity, phase, deadline, and lifecycle.
type RouteAssembler struct {
	id, phase, digest string
	total, next       int
	data              []byte
}

func (a *RouteAssembler) Add(m RouteMessage) (string, bool, error) {
	if m.Kind != "sdp" || m.Version != 1 || !ValidDisplayID(m.ID) || (m.Phase != "offer" && m.Phase != "answer") || m.Total < 1 || m.Total > (RouteMaxSDP+RouteChunkBytes-1)/RouteChunkBytes || m.Index < 0 || m.Index >= m.Total || len(m.Data) < 1 || len(m.Data) > RouteChunkBytes || len(m.Digest) != 64 {
		return "", false, fmt.Errorf("invalid route SDP chunk")
	}
	if _, err := hex.DecodeString(m.Digest); err != nil {
		return "", false, fmt.Errorf("invalid route digest")
	}
	if a.next == 0 {
		if m.Index != 0 {
			return "", false, fmt.Errorf("route chunk out of order")
		}
		a.id = m.ID
		a.phase = m.Phase
		a.digest = m.Digest
		a.total = m.Total
	}
	if a.id != m.ID || a.phase != m.Phase || a.digest != m.Digest || a.total != m.Total || a.next != m.Index || len(a.data)+len(m.Data) > RouteMaxSDP {
		return "", false, fmt.Errorf("route chunk mismatch")
	}
	a.data = append(a.data, m.Data...)
	a.next++
	if a.next != a.total {
		return "", false, nil
	}
	hash := sha256.Sum256(a.data)
	if hex.EncodeToString(hash[:]) != a.digest {
		return "", false, fmt.Errorf("route SDP digest mismatch")
	}
	sdp := string(a.data)
	if !strings.HasPrefix(sdp, "v=0") {
		return "", false, fmt.Errorf("invalid route SDP")
	}
	return sdp, true, nil
}
