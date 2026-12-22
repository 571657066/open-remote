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

package viewer

import (
	"encoding/binary"
	"sync"

	"github.com/pepedd864/open-remote/internal/hostio"
	"github.com/pion/rtp"
)

const (
	fecRingSize       = 256
	fecMaxPending     = 64
	fecRecoveredQueue = 128
)

type fecMediaCopy struct {
	valid   bool
	seq     uint16
	ts      uint32
	marker  bool
	pt      uint8
	payload []byte
}

type fecParityGroup struct {
	ssrc    uint32
	baseSeq uint16
	count   int
	xorTS   uint32
	xorLen  uint16
	xorMPT  byte
	xorBuf  []byte
}

type fecStreamReceiver struct {
	ssrc    uint32
	ring    [fecRingSize]fecMediaCopy
	pending []fecParityGroup
	out     chan *rtp.Packet
}

// fecReceiver reconstructs missing video RTP packets from "fec-v1" XOR parity
// messages and injects recovered packets immediately (0 ms NACK wait) into
// receiveVideoFrames. Shared by all native Go viewers (macOS/Windows/Android/iOS/bench);
// completely inert when connected to legacy hosts that do not open "fec-v1".
type fecReceiver struct {
	mu      sync.Mutex
	streams map[uint32]*fecStreamReceiver
}

var viewerFECs sync.Map // map[*webrtc.PeerConnection]*fecReceiver

func newFECReceiver() *fecReceiver {
	return &fecReceiver{streams: make(map[uint32]*fecStreamReceiver)}
}

func (r *fecReceiver) getOrCreateLocked(ssrc uint32) *fecStreamReceiver {
	st := r.streams[ssrc]
	if st == nil {
		st = &fecStreamReceiver{ssrc: ssrc}
		r.streams[ssrc] = st
	}
	return st
}

// attach registers the live recovery channel for a video track's SSRC.
func (r *fecReceiver) attach(ssrc uint32) <-chan *rtp.Packet {
	r.mu.Lock()
	defer r.mu.Unlock()
	st := r.getOrCreateLocked(ssrc)
	st.out = make(chan *rtp.Packet, fecRecoveredQueue)
	return st.out
}

func (r *fecReceiver) detach(ssrc uint32) {
	r.mu.Lock()
	defer r.mu.Unlock()
	delete(r.streams, ssrc)
}

func (r *fecReceiver) onMedia(pkt *rtp.Packet) {
	if r == nil || pkt == nil || len(pkt.Payload) == 0 {
		return
	}
	r.mu.Lock()
	st := r.getOrCreateLocked(pkt.SSRC)
	if !st.store(pkt) {
		r.mu.Unlock()
		return
	}
	recovered := st.tryRecoverPending()
	out := st.out
	r.mu.Unlock()

	if out != nil {
		for _, rec := range recovered {
			select {
			case out <- rec:
			default:
			}
		}
	}
}

func (r *fecReceiver) onFEC(raw []byte) {
	if r == nil || len(raw) <= hostio.FECHeaderLen {
		return
	}
	if raw[0] != hostio.FECVersion {
		return
	}
	count := int(raw[1])
	if count <= 0 || count > 32 {
		return
	}
	g := fecParityGroup{
		baseSeq: binary.BigEndian.Uint16(raw[2:4]),
		ssrc:    binary.BigEndian.Uint32(raw[4:8]),
		count:   count,
		xorTS:   binary.BigEndian.Uint32(raw[8:12]),
		xorLen:  binary.BigEndian.Uint16(raw[12:14]),
		xorMPT:  raw[14],
		xorBuf:  append([]byte(nil), raw[hostio.FECHeaderLen:]...),
	}

	r.mu.Lock()
	st := r.getOrCreateLocked(g.ssrc)
	var recovered []*rtp.Packet
	if pkt, state := st.evaluate(g); state == fecRecovered {
		st.store(pkt)
		recovered = append(recovered, pkt)
		recovered = append(recovered, st.tryRecoverPending()...)
	} else if state == fecNeedMore {
		st.pending = append(st.pending, g)
		if len(st.pending) > fecMaxPending {
			st.pending = st.pending[len(st.pending)-fecMaxPending:]
		}
	}
	out := st.out
	r.mu.Unlock()

	if out != nil {
		for _, rec := range recovered {
			select {
			case out <- rec:
			default:
			}
		}
	}
}

type fecEvalState int

const (
	fecComplete fecEvalState = iota
	fecRecovered
	fecNeedMore
	fecInvalid
)

func (st *fecStreamReceiver) store(pkt *rtp.Packet) bool {
	slot := &st.ring[pkt.SequenceNumber%fecRingSize]
	if slot.valid && slot.seq == pkt.SequenceNumber {
		return false
	}
	cp := make([]byte, len(pkt.Payload))
	copy(cp, pkt.Payload)
	*slot = fecMediaCopy{
		valid:   true,
		seq:     pkt.SequenceNumber,
		ts:      pkt.Timestamp,
		marker:  pkt.Marker,
		pt:      pkt.PayloadType,
		payload: cp,
	}
	return true
}

func (st *fecStreamReceiver) lookup(seq uint16) *fecMediaCopy {
	slot := &st.ring[seq%fecRingSize]
	if slot.valid && slot.seq == seq {
		return slot
	}
	return nil
}

func (st *fecStreamReceiver) evaluate(g fecParityGroup) (*rtp.Packet, fecEvalState) {
	missingCount := 0
	var missingSeq uint16
	for i := 0; i < g.count; i++ {
		seq := g.baseSeq + uint16(i)
		if st.lookup(seq) == nil {
			missingCount++
			missingSeq = seq
			if missingCount > 1 {
				return nil, fecNeedMore
			}
		}
	}
	if missingCount == 0 {
		return nil, fecComplete
	}
	ts := g.xorTS
	plen := g.xorLen
	mpt := g.xorMPT
	buf := make([]byte, len(g.xorBuf))
	copy(buf, g.xorBuf)
	for i := 0; i < g.count; i++ {
		seq := g.baseSeq + uint16(i)
		if seq == missingSeq {
			continue
		}
		m := st.lookup(seq)
		ts ^= m.ts
		plen ^= uint16(len(m.payload))
		mmpt := m.pt & 0x7F
		if m.marker {
			mmpt |= 0x80
		}
		mpt ^= mmpt
		limit := min(len(buf), len(m.payload))
		for j := 0; j < limit; j++ {
			buf[j] ^= m.payload[j]
		}
	}
	if int(plen) == 0 || int(plen) > len(buf) {
		return nil, fecInvalid
	}
	payload := make([]byte, plen)
	copy(payload, buf[:plen])
	return &rtp.Packet{
		Header: rtp.Header{
			Version:        2,
			Marker:         mpt&0x80 != 0,
			PayloadType:    mpt & 0x7F,
			SequenceNumber: missingSeq,
			Timestamp:      ts,
			SSRC:           g.ssrc,
		},
		Payload: payload,
	}, fecRecovered
}

func (st *fecStreamReceiver) tryRecoverPending() []*rtp.Packet {
	var all []*rtp.Packet
	for {
		progressed := false
		keep := st.pending[:0]
		for _, g := range st.pending {
			pkt, state := st.evaluate(g)
			switch state {
			case fecRecovered:
				st.store(pkt)
				all = append(all, pkt)
				progressed = true
			case fecNeedMore:
				keep = append(keep, g)
			}
		}
		st.pending = keep
		if !progressed {
			break
		}
	}
	return all
}
